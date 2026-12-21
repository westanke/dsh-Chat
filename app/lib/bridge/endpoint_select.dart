/// DSH1 候选地址探活择优（IKX5KQ）。
///
/// 桥把 `DSH1:` 里的 `endpoints` 从一条改成**有序候选列表**（隧道在前，其后是
/// 局域网/虚拟网地址）。客户端不能只取首个：一份码要「在家走 LAN、在外走隧道」，
/// 就得把所有候选都留着，连接时并发探活、择优，失败再换下一条。
///
/// 择优顺序（用户 2026-11-23 定的口径）：**局域网 → 虚拟网 → 隧道 → 其它**，
/// 同一档里按延迟取最快，并列时上次成功过的地址优先。
/// 这样在家一定走局域网（哪怕比隧道慢几十毫秒），在外才落到隧道；
/// 虚拟网（100.64/10 CGNAT，Tailscale 之类）排在隧道前面，因为它通常更直连。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../design/l10n.dart';
import 'beyond_service.dart';
import 'dlog.dart';

/// 地址类型，同时也是择优的档位（值越小越优先）：
/// `lan` 局域网 → `ipv6` IPv6 直连 → `virtualNet` 虚拟网（100.64/10）→ `tunnel` 隧道 →
/// `other` 公网 → `devbridge` 华为隧道（**最后一位，托底**）。
///
/// 2026-12-21 用户口径「能省就省钱」：公网 IPv6 能直连就不走 VPN/隧道，
/// 故 IPv6 排在虚拟网（比扬云 TUN）之前。华为 DevBridge 单列一档而不是并进
/// `tunnel`：用户口径「华为要设置为最后一个，这是托底的」——它经公网中转，
/// 只有当局域网/IPv6/虚拟网/其它隧道都不通时才用。
enum EndpointKind { lan, ipv6, virtualNet, tunnel, other, devbridge }

/// 慢链路隧道（Cloudflare / ngrok / 华为 DevBridge）统一判定：
/// 宽超时、单条也要探活、历史记录不落库，三处消费者共用这一个口径。
bool isTunnelLike(String baseUrl) {
  final kind = classifyEndpoint(baseUrl);
  return kind == EndpointKind.tunnel || kind == EndpointKind.devbridge;
}

/// 普通地址（局域网 / IPv6 / 虚拟网 / 公网）单条探活超时：
/// 桥的 healthz 是纯内存应答，2.5s 足够；再长会让「两条都不通」的等待变难受。
const Duration kEndpointProbeTimeout = Duration(milliseconds: 2500);

/// 慢链路隧道（iroh / Cloudflare / ngrok / 华为 DevBridge）单条探活超时。
/// iroh 冷启动首字节实测 1.5–5.4s（见 iroh.dart `_waitUntilReachable`），
/// 用 2.5s 会把「慢」误判成「不通」；与 IrohLauncher 单次探活 12s 对齐。
const Duration kTunnelProbeTimeout = Duration(seconds: 12);

/// 按端点类型取探活超时：隧道放宽、直连保持短超时。
Duration probeTimeoutFor(String baseUrl) =>
    isTunnelLike(baseUrl) ? kTunnelProbeTimeout : kEndpointProbeTimeout;

/// 建立「IPv4 优先」的 [HttpClient]（探活与 WebSocket 握手共用）。
///
/// 背景（2026-12-01 华为审核驳回③「连接地址和令牌提示配对失败」）：隧道域名
/// （trycloudflare 等）是 A/AAAA 双栈，审核端机器**没有 IPv6** 时系统解析仍会
/// 优先返回 AAAA，TCP 连接挂起到超时，表现为「地址都探不通 / 配对失败」。
/// 这里在 `connectionFactory` 层把 TCP 钉到 IPv4 地址，同时**保留 URL 域名的
/// TLS SNI 与证书校验**——裸 socket 用 [SecureSocket.secure] 按域名升级，因此
/// 安全性不降级、也不需要把域名换成 IP。
///
/// 解析不到 IPv4（IPv6-only 地址）时回退系统默认解析，不影响纯 IPv6 场景。
HttpClient buildIpv4PreferredClient({
  Duration connectTimeout = const Duration(seconds: 5),
}) {
  final client = HttpClient();
  // 直连：系统代理会把 LAN/隧道地址也转给代理，探活就成了假阳性。
  client.findProxy = (_) => 'DIRECT';
  client.connectionFactory =
      (Uri url, String? proxyHost, int? proxyPort) async {
        assert(proxyHost == null && proxyPort == null);
        final port = url.port != 0
            ? url.port
            : (url.scheme == 'https' || url.scheme == 'wss' ? 443 : 80);
        final ipv4 = await lookupIpv4(url.host);
        final raw = ipv4 == null
            ? await Socket.connect(url.host, port, timeout: connectTimeout)
            : await Socket.connect(ipv4.address, port, timeout: connectTimeout);
        if (url.scheme == 'https' || url.scheme == 'wss') {
          final secure = await SecureSocket.secure(raw, host: url.host);
          return ConnectionTask.fromSocket(Future.value(secure), () {});
        }
        return ConnectionTask.fromSocket(Future.value(raw), () {});
      };
  return client;
}

/// 解析主机名的第一个 IPv4 地址；解析失败或只有 AAAA 返回 null。
Future<InternetAddress?> lookupIpv4(
  String host, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  try {
    final addrs = await InternetAddress.lookup(host).timeout(timeout);
    for (final a in addrs) {
      if (a.type == InternetAddressType.IPv4) return a;
    }
  } on Object {
    // 解析失败交给调用方回退默认解析路径。
  }
  return null;
}

EndpointKind classifyEndpoint(String baseUrl) {
  final host = Uri.tryParse(baseUrl)?.host ?? '';
  // 必须排在通用 'tunnel' 判断之前：hwtunnel.com 里也含 tunnel 子串。
  if (host.contains('hwtunnel.com') || host.contains('devbridge')) {
    return EndpointKind.devbridge;
  }
  if (host.contains('trycloudflare.com') ||
      host.contains('ngrok') ||
      host.contains('tunnel')) {
    return EndpointKind.tunnel;
  }
  if (isVirtualNetHost(host)) return EndpointKind.virtualNet;
  if (host.contains(':')) return EndpointKind.ipv6;
  if (isPrivateHost(host)) return EndpointKind.lan;
  return EndpointKind.other;
}

/// 虚拟网地址：100.64/10（CGNAT，Tailscale/ZeroTier 常用）。
/// 单独成档：它比隧道直连，但走 VPN，排在 IPv6 直连之后、隧道之前。
bool isVirtualNetHost(String host) {
  final v4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.').firstMatch(host.toLowerCase());
  if (v4 == null) return false;
  return int.parse(v4.group(1)!) == 100 &&
      int.parse(v4.group(2)!) >= 64 &&
      int.parse(v4.group(2)!) <= 127;
}

/// 虚拟网能力合成（纯函数，单测直接喂）。
///
/// - [scanned]：网卡枚举看到的 100.64/10 地址（Android/桌面可靠）；
/// - [beyondIp]：比扬云连上后由桥动态下发的 tunnelIp（必是 100.64/10）。
///
/// 鸿蒙的 vpn-tun 是 point-to-point / UNSPEC 接口，Flutter-OH 的
/// `NetworkInterface.list()` 枚举不到它；只看网卡会把 hasVirtualNet 误判成
/// false → `filter()` 丢掉桥的虚拟网候选 → 桥流量落到公网。所以必须把
/// 比扬云自己的 TUN 状态并进来（2026-12-21 鸿蒙真机）。
bool combineVirtualNetSignal(bool scanned, String beyondIp) =>
    scanned || isVirtualNetHost(beyondIp);

/// 去掉 IPv6 方括号与 zone id，供分类使用。
/// `Uri.host` 对 IPv6 返回不带方括号的文本，但调用方/旧测试也可能传 `[fd00::1]`。
String _bareHost(String host) {
  var h = host.trim().toLowerCase();
  if (h.startsWith('[') && h.endsWith(']')) {
    h = h.substring(1, h.length - 1);
  }
  final zone = h.indexOf('%');
  return zone == -1 ? h : h.substring(0, zone);
}

bool _isPrivateIPv6(String host) {
  final h = _bareHost(host);
  if (h == '::1' || h == '0:0:0:0:0:0:0:1') return true;
  // IPv4-mapped：`::ffff:192.168.1.5`，也接受十六进制写法。
  if (h.startsWith('::ffff:')) {
    final tail = h.substring('::ffff:'.length);
    if (tail.contains('.')) return isPrivateHost(tail);
    final parts = tail.split(':');
    if (parts.length == 2 &&
        parts.every((p) => RegExp(r'^[0-9a-f]{1,4}$').hasMatch(p))) {
      final high = int.parse(parts[0], radix: 16);
      final low = int.parse(parts[1], radix: 16);
      return isPrivateHost(
        '${high >> 8}.${high & 0xff}.${low >> 8}.${low & 0xff}',
      );
    }
    return false;
  }
  // 首段判断 fc00::/7（ULA）与 fe80::/10（link-local）。
  final firstText = h.split(':').first;
  final first = firstText.isEmpty ? 0 : int.tryParse(firstText, radix: 16);
  if (first == null) return false;
  if (first >= 0xfc00 && first <= 0xfdff) return true;
  if (first >= 0xfe80 && first <= 0xfebf) return true;
  return false;
}

/// 私有/虚拟网地址：10/8、172.16/12、192.168/16、100.64/10（CGNAT，
/// 移动/校园网常见）、回环、`.local` 与 IPv6 ULA/link-local/loopback。
/// IPv6 全球单播（2000::/3）算公网，交给隧道/直连探活而不是 LAN 优先。
bool isPrivateHost(String host) {
  if (host.isEmpty) return false;
  final h = _bareHost(host);
  if (h.isEmpty) return false;
  if (h == 'localhost' || h.endsWith('.local')) return true;
  if (h.contains(':')) return _isPrivateIPv6(h);
  final v4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$')
      .firstMatch(h);
  if (v4 != null) {
    final a = int.parse(v4.group(1)!);
    final b = int.parse(v4.group(2)!);
    if (a == 127 || a == 10) return true;
    if (a == 192 && b == 168) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 100 && b >= 64 && b <= 127) return true; // 100.64/10
    return false;
  }
  return false;
}

/// 本机当前具备的网络能力：用接口名与地址做启发式判断，不引平台插件。
class ClientNetworkCapabilities {
  const ClientNetworkCapabilities({
    required this.hasLanInterface,
    required this.lanSubnets,
    required this.hasVirtualNet,
    required this.hasIpv6,
  });

  /// 有 Wi-Fi/以太网类接口（Android `wlan0`、iOS `en0`、Linux `wlan*`/`eth*`/`en*`）。
  final bool hasLanInterface;

  /// 本机私有 IPv4 的 /24 前缀（`192.168.1`）。
  final Set<String> lanSubnets;

  /// 本机有 100.64/10 地址（Tailscale/ZeroTier 等虚拟网）。
  final bool hasVirtualNet;

  /// 本机有可用 IPv6（非 link-local）。
  final bool hasIpv6;

  static const empty = ClientNetworkCapabilities(
    hasLanInterface: false,
    lanSubnets: {},
    hasVirtualNet: false,
    hasIpv6: false,
  );

  /// 探测前过滤掉本机不可能走通的候选：
  /// - 局域网：要有同 /24 的本机地址（有网卡但不同网段也走不通）；
  /// - 虚拟网：本机得先有 100.64/10；
  /// - IPv6：本机得有非 link-local 的 IPv6；
  /// - 隧道（含华为 DevBridge）与公网永远保留（最后的兜底）。
  List<String> filter(List<String> candidates) {
    final kept = <String>[];
    for (final url in candidates) {
      final kind = classifyEndpoint(url);
      final host = Uri.tryParse(url)?.host ?? '';
      switch (kind) {
        case EndpointKind.lan:
          if (isLiteralIPv4(host)) {
            final parts = host.split('.');
            if (parts.length == 4 &&
                parts.length >= 3 &&
                lanSubnets.contains(parts.take(3).join('.'))) {
              kept.add(url);
            }
          } else if (hasLanInterface) {
            kept.add(url);
          }
        case EndpointKind.virtualNet:
          if (hasVirtualNet) kept.add(url);
        case EndpointKind.ipv6:
          if (hasIpv6) kept.add(url);
        case EndpointKind.tunnel:
        case EndpointKind.other:
        case EndpointKind.devbridge:
          kept.add(url);
      }
    }
    // 全被过滤掉时保留原表：宁可白探一次，也不能让用户连不上。
    return kept.isEmpty ? candidates : kept;
  }

  static Future<ClientNetworkCapabilities> detect() async {
    var hasLan = false;
    var hasVnet = false;
    var hasV6 = false;
    final subnets = <String>{};
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.any,
      );
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        final wifiLike =
            name.startsWith('wlan') ||
            name.startsWith('wl') ||
            name.startsWith('eth') ||
            name == 'en0' ||
            name.startsWith('en');
        for (final addr in iface.addresses) {
          if (addr.type == InternetAddressType.IPv4) {
            if (isVirtualNetHost(addr.address)) {
              hasVnet = true;
            }
            if (isPrivateHost(addr.address) &&
                !isVirtualNetHost(addr.address)) {
              if (wifiLike) {
                hasLan = true;
                final p = addr.address.split('.');
                if (p.length == 4) subnets.add(p.take(3).join('.'));
              }
            }
          } else if (addr.type == InternetAddressType.IPv6) {
            if (!addr.isLinkLocal) hasV6 = true;
          }
        }
      }
    } on Object {
      // 拿不到接口列表就按「全都不具备」处理（只留隧道兜底）。
    }
    // 比扬云 TUN 是虚拟网能力的权威信号（2026-12-21 鸿蒙真机）：
    // 鸿蒙的 vpn-tun 是 point-to-point / UNSPEC 接口，Flutter-OH 的
    // NetworkInterface.list()（走 native getifaddrs）枚举不到它，光靠网卡枚举
    // 会把 hasVirtualNet 误判成 false → filter() 丢掉桥的 100.64.x.x 虚拟网候选
    // → 桥流量落到公网（Android 能枚举到 tun 接口所以正常）。比扬云连上后
    // tunnelIp 必是桥动态下发的 100.64/10 地址，据此补正，三端一致。
    final beyondState = BeyondService.instance.state;
    hasVnet = combineVirtualNetSignal(
      hasVnet,
      beyondState.status == BeyondStatus.connected ? beyondState.tunnelIp : '',
    );
    return ClientNetworkCapabilities(
      hasLanInterface: hasLan,
      lanSubnets: subnets,
      hasVirtualNet: hasVnet,
      hasIpv6: hasV6,
    );
  }
}

/// 字面量 IPv4（排除域名）。
bool isLiteralIPv4(String host) =>
    RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host);

/// 单条地址的探活结果。
class EndpointProbe {
  const EndpointProbe({
    required this.baseUrl,
    required this.ok,
    this.latencyMs,
    this.error,
  });

  final String baseUrl;
  final bool ok;
  final int? latencyMs;
  final String? error;

  EndpointKind get kind => classifyEndpoint(baseUrl);

  /// 「192.168.1.5:3090 42ms」「…trycloudflare.com 超时」这类诊断短句。
  String get label {
    final shown = baseUrl.replaceFirst(RegExp(r'^https?://'), '');
    if (ok) return '$shown ${latencyMs ?? '?'}ms';
    return '$shown ${error ?? L10n.tr('bridge-net.s194')}';
  }
}

/// 探活一条地址：`GET /api/v1/healthz`（bridge 免鉴权端点）。
/// 返回 HTTP 状态即算可达（4xx 也证明路通了，鉴权/版本问题由握手报）。
Future<EndpointProbe> probeEndpoint(
  String baseUrl, {
  Duration? timeout,
  HttpClient? client,
}) async {
  final effective = timeout ?? probeTimeoutFor(baseUrl);
  final own = client == null;
  final http = client ?? buildIpv4PreferredClient(connectTimeout: effective);
  // 候选地址（LAN/隧道）必须直连：系统代理会把 127.0.0.1/192.168.x 也
  // 转给代理，探活结果就成了「代理通 = 地址通」的假阳性。
  http.findProxy = (uri) => 'DIRECT';
  // 共用 client 时（probeEndpoints 并发探活）别覆盖连接池的统一超时。
  if (own) http.connectionTimeout = effective;
  final sw = Stopwatch()..start();
  final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
  try {
    final req = await http
        .getUrl(Uri.parse('$base/api/v1/healthz'))
        .timeout(effective);
    final res = await req.close().timeout(effective);
    await res.drain<void>().timeout(effective);
    sw.stop();
    final status = res.statusCode;
    if (status >= 500) {
      return EndpointProbe(
        baseUrl: baseUrl,
        ok: false,
        latencyMs: sw.elapsedMilliseconds,
        error: 'HTTP $status',
      );
    }
    return EndpointProbe(
      baseUrl: baseUrl,
      ok: true,
      latencyMs: sw.elapsedMilliseconds,
    );
  } on TimeoutException {
    return EndpointProbe(
      baseUrl: baseUrl,
      ok: false,
      error: L10n.tr('bridge-net.s99'),
    );
  } on SocketException catch (e) {
    return EndpointProbe(
      baseUrl: baseUrl,
      ok: false,
      error: e.osError?.message ?? L10n.tr('bridge-net.s100'),
    );
  } on Object catch (e) {
    return EndpointProbe(baseUrl: baseUrl, ok: false, error: _short(e));
  } finally {
    if (own) http.close(force: true);
  }
}

String _short(Object e) {
  final s = e.toString();
  return s.length <= 60 ? s : '${s.substring(0, 60)}…';
}

/// 并发探活（总耗时≈最慢那条），空表返回空表。
Future<List<EndpointProbe>> probeEndpoints(
  List<String> baseUrls, {
  Duration? timeout,
  HttpClient? client,
}) async {
  if (baseUrls.isEmpty) return const [];
  Duration maxTimeout = timeout ?? Duration.zero;
  if (timeout == null) {
    for (final u in baseUrls) {
      final t = probeTimeoutFor(u);
      if (t > maxTimeout) maxTimeout = t;
    }
  }
  final own = client == null;
  final http = client ?? buildIpv4PreferredClient(connectTimeout: maxTimeout);
  try {
    // 并发探活：总耗时≈最慢那条；共用连接池，结束才关。
    return await Future.wait(
      baseUrls.map(
        (u) => probeEndpoint(
          u,
          timeout: timeout ?? probeTimeoutFor(u),
          client: http,
        ),
      ),
    );
  } finally {
    if (own) http.close(force: true);
  }
}

/// 在可达的候选里择优：先按档位（局域网 → IPv6 → 虚拟网 → 隧道 → 公网 → 华为托底），
/// 同档按延迟，并列时上次成功过的地址优先。全不可达返回 null。
String? pickEndpoint(List<EndpointProbe> probes, {String? preferred}) {
  final ok = probes.where((p) => p.ok).toList();
  if (ok.isEmpty) return null;
  ok.sort((a, b) {
    final r = a.kind.index.compareTo(b.kind.index);
    if (r != 0) return r;
    final l = (a.latencyMs ?? 1 << 30).compareTo(b.latencyMs ?? 1 << 30);
    if (l != 0) return l;
    if (preferred != null) {
      if (a.baseUrl == preferred) return -1;
      if (b.baseUrl == preferred) return 1;
    }
    return 0;
  });
  return ok.first.baseUrl;
}

/// 探活 + 择优的结果（连接页诊断面板直接读 [note]）。
class EndpointSelection {
  const EndpointSelection({required this.probes, required this.chosen});

  final List<EndpointProbe> probes;
  final String? chosen;

  bool get allFailed => chosen == null;

  /// 一句人话：「试了 2 条：LAN 42ms ✓、隧道 380ms ✓ → 选 LAN」；
  /// 全失败时逐条给原因（现在只有一条地址时也照旧能看）。
  String get note {
    if (probes.isEmpty) return '';
    final tried = probes.map((p) => p.label).join('、');
    if (chosen == null) {
      return L10n.tr('bridge-net.s101', {
        'count': probes.length,
        'tried': tried,
      });
    }
    final picked = probes.firstWhere((p) => p.baseUrl == chosen);
    final why = switch (picked.kind) {
      EndpointKind.lan => L10n.tr('bridge-net.s102'),
      EndpointKind.virtualNet => L10n.tr('bridge-net.s103'),
      EndpointKind.ipv6 => L10n.tr('bridge-net.s104'),
      EndpointKind.tunnel => L10n.tr('bridge-net.s105'),
      EndpointKind.other => L10n.tr('bridge-net.s106'),
      EndpointKind.devbridge => L10n.tr('bridge-net.s105'),
    };
    return L10n.tr('bridge-net.s107', {
      'count': probes.length,
      'tried': tried,
      'chosen': _shorten(chosen!),
      'why': why,
    });
  }

  static String _shorten(String url) =>
      url.replaceFirst(RegExp(r'^https?://'), '');
}

/// 连接前跑一次：并发探活全部候选，择优返回；全失败也把每条原因带回去。
Future<EndpointSelection> selectEndpoint(
  List<String> baseUrls, {
  String? preferred,
  Duration? timeout,
  HttpClient? client,
  ClientNetworkCapabilities? capabilities,
}) async {
  final caps = capabilities ?? await ClientNetworkCapabilities.detect();
  // 探测地址的情况必须落日志：否则「有虚拟网地址但没走虚拟网」只能靠猜。
  // 只记能力布尔值与候选条数，不记令牌/主机地址以外的敏感信息。
  // 2026-12-21：升级为 fatal（无视「诊断日志」开关）——连接走哪条路是
  // 一次性现场，关了诊断日志就没有任何证据，与 DshLog.fatal 的语义一致。
  DshLog.fatal(
    'gw net caps vnet=${caps.hasVirtualNet} lan=${caps.hasLanInterface} '
    'v6=${caps.hasIpv6} candidates=${baseUrls.length}',
  );
  final probes = await probeEndpoints(
    caps.filter(baseUrls),
    timeout: timeout,
    client: client,
  );
  // probeEndpoints 的关闭是 concurrent 的，但 Future.wait 之后才关；
  // 这里 probeEndpoints 内部已 close，无需再管。
  final chosen = pickEndpoint(probes, preferred: preferred);
  DshLog.fatal('gw endpoint select ${describeProbes(probes)} → $chosen');
  return EndpointSelection(probes: probes, chosen: chosen);
}

/// 把探活结果序列化成一行诊断（设置页/日志用）。
String describeProbes(List<EndpointProbe> probes) => probes
    .map((p) => '${p.baseUrl}=${p.ok ? '${p.latencyMs}ms' : p.error}')
    .join('; ');

/// 便于测试：把候选表去重（保序，去掉空串与尾部斜杠）。
List<String> normalizeEndpoints(Iterable<String> raw) {
  final out = <String>[];
  for (final e in raw) {
    final v = e.trim().replaceAll(RegExp(r'/+$'), '');
    if (v.isEmpty || out.contains(v)) continue;
    out.add(v);
  }
  return out;
}

/// 探活结果的 JSON 摘要（落日志/诊断，不参与业务）。
String probesToJson(List<EndpointProbe> probes) => jsonEncode([
  for (final p in probes)
    {'url': p.baseUrl, 'ok': p.ok, 'ms': p.latencyMs, 'error': p.error},
]);
