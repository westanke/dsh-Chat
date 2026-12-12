/// 主机直连（含候选探活/失败换地址），连接页与启动自动连接共用。
///
/// 为什么不放在连接页里：启动路径（main.dart 的 _autoConnect）也要同样的
/// 「先探活、再择优、记住上次地址」逻辑，复制一份必然走散（IKX5KQ）。
library;

import 'package:flutter/foundation.dart';

import '../design/app_settings.dart';
import '../design/l10n.dart';
import 'device.dart';
import 'endpoint_select.dart';
import 'gateway.dart';
import 'gitee_account.dart';
import 'hosts.dart';
import 'iroh.dart';
import 'iroh_native.dart';
import 'platform.dart';
import 'rendezvous.dart';

/// 连接成功的结果：网关 + 诊断（探了哪几条、选了哪条、为什么）。
class HostConnectResult {
  const HostConnectResult({
    required this.gateway,
    required this.host,
    this.selection,
  });

  final GatewayClient gateway;

  /// 写回后的主机记录（baseUrl=本次成功地址，preferredEndpoint 同步）。
  final DshHost host;

  /// 单条地址的老码没有探活，这里是 null。
  final EndpointSelection? selection;

  /// 一句诊断：给连接页/日志看「试了哪几条、哪条成了」。
  String get note =>
      selection?.note ?? L10n.tr('bridge-net.s21', {'url': gateway.baseUrl});
}

/// 当前活着的 iroh 隧道（整个 App 生命周期最多一条）。
///
/// 留着引用是为了「换主机/换 relay 时先停旧的」：两条 sidecar 同时占端口没意义，
/// 而且旧的就挂在旧 relay 上。
IrohTunnel? _activeIroh;

/// 关掉正在跑的 iroh 隧道（设置页改开关/换中继时调用）。
Future<void> stopIrohTunnel() async {
  final t = _activeIroh;
  _activeIroh = null;
  await t?.stop();
}

/// 自动配对阶段能不能用会合点的 ticket 起 iroh。
///
/// 判据只看「有没有 ticket + 平台能不能跑」：设置开关管的是**优先**，不是**允许**——
/// 另一台电脑的桥只开了 iroh 时，开关默认关着也必须能配对，否则用户永远拿不到设备令牌
/// （连接页就停在「地址拿到了，但自动配对失败」）。
bool canAutoPairOverIroh(String? ticket, [TargetPlatform? platform]) {
  final t = DshHost.cleanTicket(ticket);
  return t != null && irohPlatformSupported(platform);
}

/// 连接阶段：给「连接进度」面板用的四步，顺序就是用户看到的上到下。
///
/// 放在 bridge 层是为了让进度**来自真实动作**（探活、握手），而不是 UI 猜时间轴；
/// UI 只负责把阶段翻译成文案。
enum ConnectPhase { verifyDevice, pickRoute, secureChannel, loadWorkspace }

/// 阶段回调；[detail] 是这一步的补充（命中的地址、iroh 隧道、失败原因等）。
typedef ConnectPhaseSink = void Function(ConnectPhase phase, [String? detail]);

/// 直连地址全失败后，要不要起 iroh 兜底。
///
/// 2026-12-10 用户口径：**局域网能连就必须走局域网**，iroh 只作兜底 —— 它要经中继打洞
/// （首字节 1.5–5.4s，同网段 direct 10–20ms），在局域网里绕一圈既慢又费流量。
/// 所以这里不再有「设置开着就抢在地址前面」的语义：设置开关 = 允许在地址全灭时起隧道。
bool shouldFallbackToIroh({
  required bool settingEnabled,
  String? ticket,
  TargetPlatform? platform,
}) => settingEnabled && canAutoPairOverIroh(ticket, platform);

/// 令牌/鉴权类失败换地址也一样，别再花 20s 起隧道去撞同一堵墙。
bool _looksAuthFailure(String message) {
  final m = message.toLowerCase();
  return m.contains('token_invalid') ||
      m.contains('令牌') ||
      m.contains('unauthorized') ||
      m.contains('401');
}

/// iroh 隧道能给出的本地 baseUrl；不该用/用不了时返回 null。
///
/// 判据顺序（任何一条不满足就回落旧路径，绝不让实验通道把连接搞挂）：
/// 有 ticket → 平台能 fork/exec（或进程内 JNI/FFI）→ sidecar 起来且端到端能打通。
/// [force] 为真时忽略设置开关，只在「地址都不通」的兜底路径里用。
Future<String?> _startIrohTunnel(
  String? rawTicket, {
  bool force = false,
  void Function(String message)? onProgress,
}) async {
  final ticket = DshHost.cleanTicket(rawTicket);
  if (ticket == null) return null;
  if (!force && !appSettings.irohEnabled) return null;
  if (!irohPlatformSupported()) {
    onProgress?.call(L10n.tr('bridge-net.s23'));
    return null;
  }
  final relayMode = IrohRelayMode.fromName(appSettings.irohRelayMode);
  final relayUrl = appSettings.irohRelayUrl;
  if (relayMode == IrohRelayMode.custom && !validIrohRelayUrl(relayUrl)) {
    onProgress?.call(L10n.tr('bridge-net.s24'));
    return null;
  }
  // 同一个 ticket 的隧道还活着就复用：自动配对刚起过一条，紧接着的 connectHost
  // 别把它停掉重建（重建要再等一次 QUIC 打洞）。
  final active = _activeIroh;
  if (active != null && active.running && active.ticket == ticket) {
    return active.baseUrl;
  }
  await stopIrohTunnel();
  // Android 走 App 进程内的 JNI（子进程拿不到 Android context，iroh 的网卡枚举会 panic）；
  // 桌面端仍用随包的 sidecar 可执行文件。
  final inProcess = irohInProcessSupported;
  final bin = inProcess ? '' : await DshPlatform.irohBinaryPath();
  if (!inProcess && (bin == null || bin.isEmpty)) {
    onProgress?.call(L10n.tr('bridge-net.s25'));
    return null;
  }
  onProgress?.call(L10n.tr('bridge-net.s26'));
  try {
    final tunnel =
        await IrohLauncher(
          binaryPath: bin,
          startInProcess: inProcess ? startIrohInProcess : null,
        ).start(
          ticket: ticket,
          binPath: bin ?? '',
          relayMode: relayMode,
          relayUrl: relayUrl,
        );
    _activeIroh = tunnel;
    onProgress?.call(L10n.tr('bridge-net.s27', {'url': tunnel.baseUrl}));
    return tunnel.baseUrl;
  } on IrohLaunchException catch (e) {
    debugPrint('[iroh] $e');
    onProgress?.call(L10n.tr('bridge-net.s28', {'error': e}));
    return null;
  }
}

/// 首次连接（还没有设备令牌）时，用会合点下发的 ticket 起隧道，在本地回环上自动配对。
///
/// 为什么不能只靠 [connectHost]：那条路要求已有 token；而「地址拿到了但自动配对失败」
/// 正是另一台电脑的桥只开了 iroh、直连地址全不可达的现场，此时没有别的地方能用 ticket。
Future<({String baseUrl, String token})?> autoPairOverIroh(
  String ticket, {
  required String key,
  required String deviceName,
  void Function(String message)? onProgress,
}) async {
  final base = await _startIrohTunnel(
    ticket,
    force: true,
    onProgress: onProgress,
  );
  if (base == null) return null;
  try {
    final token = await autoPairWithBridge(base, key, deviceName);
    return (baseUrl: base, token: token);
  } on GiteeAccountException catch (e) {
    onProgress?.call(L10n.tr('bridge-net.s29', {'error': e.message}));
    return null;
  }
}

/// 登录过 Gitee 就顺带拿一次账号里的会合地址**与 iroh ticket**（同账号自动发现）。
/// 失败静默忽略：Gitee 慢/断网不该拖住正常连接。
///
/// 为什么 ticket 也在这里刷：iroh 的 ticket 随会合点下发（桥侧
/// `RendezvousPayload.iroh`），客户端只有连之前那一次机会把它落到主机记录里 ——
/// 少了这一步，`/remote iroh` 那边开着的隧道对手机就等于不存在。
Future<DshHost> _withGiteeAccount(DshHost host) async {
  final all = await _discoverHostsIfLoggedIn();
  if (all == null || all.isEmpty) return host;
  // 多服务端：只认**同一条清单**里的地址。以前无条件并入 `state.json` 的地址，
  // 两台桥同账号时会把 baseUrl 改成另一台的（令牌随即 4001 TOKEN_INVALID）。
  GiteeDiscovery? found;
  for (final h in all) {
    if (host.rendezvousPath != null && h.manifestPath == host.rendezvousPath) {
      found = h;
      break;
    }
  }
  if (found == null && all.length == 1) found = all.first;
  if (found == null) return host;
  final merged = mergeEndpointTable(
    found.addresses,
    host.candidates,
    keep: host.baseUrl,
  );
  final base = host.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  return host.copyWith(
    baseUrl: merged.contains(base)
        ? base
        : (merged.isEmpty ? host.baseUrl : merged.first),
    endpoints: merged,
    irohTicket: found.irohTicket ?? host.irohTicket,
  );
}

/// 已登录就拉该账号下全部桥；没登录、网络失败、令牌失效都返回 null（不打扰连接）。
Future<List<GiteeDiscovery>?> _discoverHostsIfLoggedIn() async {
  final tokens = await GiteeAccountStore.load();
  if (tokens == null) return null;
  try {
    return await discoverRendezvousHosts();
  } on Object {
    return null;
  }
}

/// 连接失败：把探活诊断一起带出来（否则用户只知道「连不上」）。
class HostConnectException implements Exception {
  HostConnectException(this.message, {this.note = ''});

  final String message;
  final String note;

  @override
  String toString() => note.isEmpty ? message : '$message；$note';
}

/// 一条候选地址的连接预算：隧道端点 RTT 比局域网高一个量级，握手要给足时间。
class EndpointTimeouts {
  const EndpointTimeouts({required this.connect, required this.hello});

  final Duration connect;
  final Duration hello;
}

/// 隧道地址放宽到 20s/15s，局域网保持 10s/8s。
///
/// 为什么按端点类型分：现场实测手机到 trycloudflare 的 ICMP RTT 288ms、本机 wss 握手
/// 2.2s；同一个 10s 预算在弱网下会把「慢」判成「不通」，而局域网没有这个必要。
EndpointTimeouts timeoutsFor(String baseUrl) =>
    classifyEndpoint(baseUrl) == EndpointKind.tunnel
    ? const EndpointTimeouts(
        connect: Duration(seconds: 20),
        hello: Duration(seconds: 15),
      )
    : const EndpointTimeouts(
        connect: Duration(seconds: 10),
        hello: Duration(seconds: 8),
      );

/// 这组候选要不要先探活。
///
/// 多候选必然要探（择优）；**单条的隧道地址也要探** —— 不探就分不清「手机到不了
/// Cloudflare」和「到得了但桥握手超时」，现场只能看到一句 RequestException(TIMEOUT)。
/// 局域名单条不探，省一个 RTT。
bool shouldProbeCandidates(List<String> candidates) {
  if (candidates.length > 1) return true;
  if (candidates.isEmpty) return false;
  return classifyEndpoint(candidates.first) == EndpointKind.tunnel;
}

/// 探活择优后连接；失败按候选表轮换重试（每条最多试一次）。
/// 成功后把本次地址写回主机记录，下次启动先试它。
Future<HostConnectResult> connectHost(
  DshHost host, {
  Duration probeTimeout = kEndpointProbeTimeout,
  void Function(String message)? onProgress,
  ConnectPhaseSink? onPhase,
}) async {
  onPhase?.call(ConnectPhase.verifyDevice);
  final token = host.token;
  if (token == null || token.isEmpty) {
    throw HostConnectException(L10n.tr('bridge-net.s30'));
  }
  // 直连优先（2026-12-10 用户要求）：会合刷新后的局域网/公网地址能连就走地址，
  // iroh 只在**直连全部不通**时兜底。
  var refreshed = await _withGiteeAccount(await applyRendezvous(host));
  // 合并后的候选表再清洗一次：丢掉失效的 iroh 回环与重复项，
  // 不让老记录里堆积的地址拖慢每次重连（真机反馈 2026-12-12）。
  refreshed = refreshed.copyWith(
    endpoints: mergeEndpointTable(const [], refreshed.endpoints),
  );
  final candidates = refreshed.candidates;
  EndpointSelection? selection;
  var target = refreshed.baseUrl;
  final failures = <String>[];
  var directUnreachable = false;
  if (shouldProbeCandidates(candidates)) {
    onPhase?.call(
      ConnectPhase.pickRoute,
      L10n.tr('bridge-net.s31', {'count': candidates.length}),
    );
    onProgress?.call(L10n.tr('bridge-net.s32', {'count': candidates.length}));
    selection = await selectEndpoint(
      candidates,
      preferred: refreshed.preferredEndpoint ?? refreshed.baseUrl,
      timeout: probeTimeout,
    );
    onProgress?.call(selection.note);
    onPhase?.call(
      ConnectPhase.pickRoute,
      selection.chosen == null
          ? L10n.tr('bridge-net.s33')
          : _shortUrl(selection.chosen!),
    );
    final chosen = selection.chosen;
    if (chosen == null) {
      directUnreachable = true;
    } else {
      target = chosen;
    }
  }
  if (!directUnreachable) {
    onPhase?.call(ConnectPhase.secureChannel, _shortUrl(target));
    try {
      return await _retry(
        host: refreshed,
        token: token,
        candidates: candidates,
        start: target,
        selection: selection,
        failures: failures,
        onPhase: onPhase,
      );
    } on HostConnectException catch (e) {
      debugPrint('[iroh] 直连失败，准备兜底: $e');
      onProgress?.call(L10n.tr('bridge-net.s35'));
      failures.add(e.message);
    }
  }

  // 只有一种情况值得起隧道：地址全灭（探活或握手都不通），且不是鉴权问题。
  final authBlocked = failures.any(_looksAuthFailure);
  if (!authBlocked &&
      shouldFallbackToIroh(
        settingEnabled: appSettings.irohEnabled,
        ticket: refreshed.irohTicket,
      )) {
    onPhase?.call(ConnectPhase.pickRoute, L10n.tr('bridge-net.s36'));
    onProgress?.call(L10n.tr('bridge-net.s37'));
    final fallback = await _startIrohTunnel(
      refreshed.irohTicket,
      force: true,
      onProgress: onProgress,
    );
    if (fallback != null) {
      onPhase?.call(ConnectPhase.secureChannel, L10n.tr('bridge-net.s36'));
      try {
        return await _connectOverIroh(refreshed, fallback, token);
      } on Object catch (e) {
        debugPrint('[iroh] 兜底连接失败: $e');
        onProgress?.call(L10n.tr('bridge-net.s39', {'error': e}));
        await stopIrohTunnel();
        failures.add(L10n.tr('bridge-net.s40', {'error': e}));
      }
    }
  } else if (directUnreachable &&
      !authBlocked &&
      refreshed.irohTicket != null) {
    failures.add(L10n.tr('bridge-net.s41'));
  }

  throw HostConnectException(
    directUnreachable
        ? L10n.tr('bridge-net.s42')
        : (failures.isEmpty ? L10n.tr('bridge-net.s43') : failures.join('；')),
    note: selection?.note ?? '',
  );
}

/// 走 iroh 隧道建会话：首字节要等 QUIC 打洞，预算比局域网宽。
Future<HostConnectResult> _connectOverIroh(
  DshHost host,
  String base,
  String token,
) async {
  const budget = EndpointTimeouts(
    connect: Duration(seconds: 20),
    hello: Duration(seconds: 15),
  );
  final gateway = GatewayClient(
    baseUrl: base,
    connectTimeout: budget.connect,
    helloTimeout: budget.hello,
  )..token = token;
  await gateway.connect();
  return HostConnectResult(
    gateway: gateway,
    host: host.copyWith(baseUrl: base, preferredEndpoint: base),
  );
}

/// 账号下发现、但本机还没有令牌的桥：先自动配对，再连上它。
///
/// 为什么单独一条路：会合清单只带地址与 autoPairKey，**不带设备令牌**；
/// 拿当前连着的另一台桥的令牌去连它必然 4001 TOKEN_INVALID（真机踩过）。
/// 这里按清单地址逐条配对，全灭但有 iroh ticket 时再起隧道在回环上配对。
Future<HostConnectResult> pairDiscoveredBridge(
  GiteeDiscovery found, {
  void Function(String message)? onProgress,
  ConnectPhaseSink? onPhase,
}) async {
  onPhase?.call(ConnectPhase.verifyDevice, L10n.tr('bridge-net.s44'));
  final addresses = [
    for (final a in found.addresses)
      if (a.trim().isNotEmpty) a.trim(),
  ];
  final failures = <String>[];
  String? token;
  String? base;
  for (final address in addresses) {
    onPhase?.call(ConnectPhase.pickRoute, _shortUrl(address));
    onProgress?.call(L10n.tr('bridge-net.s45', {'host': _shortUrl(address)}));
    try {
      token = await autoPairWithBridge(
        address,
        found.autoPairKey,
        DshDevice.displayName,
      );
      base = address;
      break;
    } on GiteeAccountException catch (e) {
      failures.add('${_shortUrl(address)}：${e.message}');
    } on Object {
      failures.add(L10n.tr('bridge-net.s46', {'host': _shortUrl(address)}));
    }
  }
  // 只开了 iroh 的桥在局域网/公网都不可达，但清单里有 ticket —— 起隧道在回环上配对。
  var overIroh = false;
  if (token == null || base == null) {
    onPhase?.call(ConnectPhase.pickRoute, L10n.tr('bridge-net.s36'));
    final via = await autoPairOverIroh(
      found.irohTicket ?? '',
      key: found.autoPairKey,
      deviceName: DshDevice.displayName,
      onProgress: onProgress,
    );
    if (via != null) {
      token = via.token;
      base = via.baseUrl;
      overIroh = true;
    }
  }
  if (token == null || base == null) {
    throw HostConnectException(
      L10n.tr('bridge-net.s47', {'count': failures.length}),
      note: failures.join('；'),
    );
  }
  // iroh 回环端口每次启动都变，主机 id 不能用它做种子（否则每次切换都新建一条记录）。
  final seed = overIroh
      ? (addresses.isEmpty ? found.deviceName : addresses.first)
      : base;
  final host = DshHost(
    id: DshHost.stableId(seed),
    displayName: found.deviceName.isEmpty ? 'DSH Bridge' : found.deviceName,
    baseUrl: base,
    token: token,
    lastUsedAt: DateTime.now().millisecondsSinceEpoch,
    endpoints: mergeEndpointTable(addresses, const []),
    preferredEndpoint: base,
    rendezvousPath: found.manifestPath,
    irohTicket: found.irohTicket,
  );
  final result = await connectHost(host, onProgress: onProgress);
  return HostConnectResult(
    gateway: result.gateway,
    host: result.host.copyWith(token: token),
    selection: result.selection,
  );
}

/// 用一次性配对码换令牌，多候选时同样先探活、失败换地址（桥 `/remote tunnel` 的一行短码入口）。
///
/// 为什么不复用 [connectHost]：那条路要有 token；这里恰恰是**还没有 token**、
/// 要先在选中的地址上完成配对。配对只在一条地址上做——成功了就把整张候选表
/// 记进主机记录，之后自动连接按 [connectHost] 的规则探活换址。
Future<HostConnectResult> pairHost(
  DshHost host, {
  required String code,
  required String deviceId,
  required String deviceName,
  Duration probeTimeout = kEndpointProbeTimeout,
  void Function(String message)? onProgress,
}) async {
  final candidates = host.candidates;
  if (candidates.isEmpty) {
    throw HostConnectException(L10n.tr('bridge-net.s48'));
  }
  EndpointSelection? selection;
  if (shouldProbeCandidates(candidates)) {
    onProgress?.call(L10n.tr('bridge-net.s32', {'count': candidates.length}));
    selection = await selectEndpoint(
      candidates,
      preferred: host.preferredEndpoint ?? host.baseUrl,
      timeout: probeTimeout,
    );
    onProgress?.call(selection.note);
  }
  final order = <String>[
    if (selection?.chosen != null) selection!.chosen!,
    ...candidates.where((url) => url != selection?.chosen),
  ];
  final failures = <String>[];
  for (final target in order) {
    final budget = timeoutsFor(target);
    onProgress?.call(L10n.tr('bridge-net.s49', {'host': _shortUrl(target)}));
    final gateway = GatewayClient(
      baseUrl: target,
      connectTimeout: budget.connect,
      helloTimeout: budget.hello,
    );
    try {
      await gateway.pair(code: code, newDeviceId: deviceId, name: deviceName);
      gateway.setEndpointCandidates(candidates);
      final now = DateTime.now().millisecondsSinceEpoch;
      final updated = host.copyWith(
        baseUrl: gateway.baseUrl,
        preferredEndpoint: gateway.baseUrl,
        lastUsedAt: now,
      );
      await DshHosts.upsert(updated);
      return HostConnectResult(
        gateway: gateway,
        host: updated,
        selection: selection,
      );
    } on Object catch (e) {
      failures.add('$target：${e is RequestException ? e.message : e}');
      gateway.dispose();
    }
  }
  throw HostConnectException(
    L10n.tr('bridge-net.s50', {'errors': failures.join('；')}),
    note: selection?.note ?? '',
  );
}

String _shortUrl(String url) => url.replaceFirst(RegExp(r'^https?://'), '');

/// 从 [start] 起按候选表继续试（每条一次），成功则写回主机记录。
Future<HostConnectResult> _retry({
  required DshHost host,
  required String token,
  required List<String> candidates,
  required String start,
  required EndpointSelection? selection,
  required List<String> failures,
  ConnectPhaseSink? onPhase,
}) async {
  var target = start;
  final tried = <String>{};
  while (!tried.contains(target)) {
    tried.add(target);
    final budget = timeoutsFor(target);
    final gateway = GatewayClient(
      baseUrl: target,
      connectTimeout: budget.connect,
      helloTimeout: budget.hello,
    )..token = token;
    gateway.setEndpointCandidates(candidates);
    try {
      await gateway.connect();
      final now = DateTime.now().millisecondsSinceEpoch;
      final updated = host.copyWith(
        baseUrl: gateway.baseUrl,
        preferredEndpoint: gateway.baseUrl,
        lastUsedAt: now,
      );
      await DshHosts.upsert(updated);
      return HostConnectResult(
        gateway: gateway,
        host: updated,
        selection: selection,
      );
    } on Object catch (e) {
      failures.add('$target：${e is RequestException ? e.message : e}');
      gateway.dispose();
      // 令牌被吊销/失效这一类，换地址也是同样的结果，别把用户等满每条预算。
      if (e is RequestException && e.code == 'AUTH_FAILED') break;
      final rotated = gateway.rotateEndpoint();
      target = gateway.baseUrl;
      if (!rotated) break;
      onPhase?.call(
        ConnectPhase.secureChannel,
        L10n.tr('bridge-net.s51', {'host': _shortUrl(target)}),
      );
    }
  }
  throw HostConnectException(failures.join('；'), note: selection?.note ?? '');
}
