/// 连接设置页（对应官方 App 的登录页位）：
/// 历史主机点击直连（真机反馈 2026-11-04 第 8 项）+ DSH1 配置文本导入
/// + 手动配对（bridge 地址 + 配对码）三级路径。
/// 配对/导入成功后凭证写入 DshCredentials 并 upsert 进 DshHosts。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/beyond_service.dart';
import '../bridge/bridge_version.dart';
import '../bridge/credentials.dart';
import '../bridge/device.dart';
import '../bridge/gitee_account.dart';
import '../bridge/gateway.dart';
import '../bridge/host_connect.dart';
import 'beyond_page.dart';
import 'connect_progress.dart';
import 'language_selector.dart';
import '../bridge/hosts.dart';
import '../bridge/pairing_link.dart';
import '../bridge/rendezvous.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';

class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key, required this.onReady, required this.colors});

  final void Function(GatewayClient gateway, DshHost? host) onReady;
  final DsColors colors;

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

/// 连接方式分类：会合服务 / 配置码导入 / 手动填写。
/// 一次只展开一类，没在用的收起（用户 2026-12-07 反馈：分类整合、收缩未使用项）。
enum _ConnectSection { rendezvous, configCode, manual }

class _ConnectPageState extends State<ConnectPage> {
  // 手动填写的默认地址：桥默认监听 3090，指向同一网段的主机（用户 2026-12-07 指定）。
  final _host = TextEditingController(text: 'http://192.168.1.126:3090');
  final _code = TextEditingController();
  final _giteeToken = TextEditingController();
  final _tokenFocus = FocusNode(); // 令牌已保存时，聚焦即全选，输入直接覆盖
  /// 令牌连接选哪家平台；账号授权那条路仍仅支持 Gitee。
  RendezvousPlatform _tokenPlatform = RendezvousPlatform.gitee;
  /// Gitee 账号 OAuth 授权默认收起：令牌登录置顶，账号授权点开才出现
  /// （用户 2026-12-16 定，issue IL3H0C）。
  bool _oauthExpanded = false;
  final _config = TextEditingController(); // 会合码 / DSH1: / 「地址#配对码」
  final _deviceId =
      'dsh-chat-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
  bool _busy = false;

  /// 当前连接进度面板；页面被替换/销毁时在 dispose 里收掉它 ——
  /// 否则「启动自动连接成功把页面换成聊天页」和「用户刚点了历史主机」撞车时，
  /// 面板会留在聊天页上面永远关不掉（真机反馈 2026-12-12）。
  ConnectProgressHost? _progressSheet;
  _ConnectSection? _open = _ConnectSection.rendezvous;

  /// 用户有没有手动展开过分组：有历史主机时默认全收起（省一屏高度），
  /// 但用户自己点开的不能被后面的异步加载又收回去。
  bool _openTouched = false;
  String? _error;
  String? _probeNote; // 探活诊断：试了哪几条、哪条成了（IKX5KQ）

  /// 整个连接过程的硬上限：探活 2.5s×N + 每条配对握手都有各自超时，
  /// 正常远用不到 2 分钟；超过这个数说明卡在某个不可取消的等待上，
  /// 必须把界面从 busy 里放出来（否则用户只看见按钮变灰、没有报错）。
  static const Duration _connectBudget = Duration(minutes: 2);

  void _onProgress(String message) {
    if (!mounted) return;
    setState(() => _probeNote = message);
  }

  DshHost? _failedHost; // 直连失败的主机，供「删除这条失效记录」定位
  List<DshHost> _hosts = const [];

  DsColors get c => widget.colors;

  @override
  void initState() {
    super.initState();
    // 令牌默认保存：上次粘贴的令牌回填，obscure 后只显示成 *；点击聚焦全选，
    // 直接输入就是覆盖旧令牌。main() 里的 RendezvousStore.load() 是异步的，
    // 这里再读一次，避免首帧时静态字段还是空的。
    _giteeToken.text = RendezvousStore.giteeToken;
    _tokenPlatform = RendezvousStore.tokenPlatform;
    RendezvousStore.load().then((_) {
      if (!mounted || _giteeToken.text.isNotEmpty) return;
      setState(() {
        _giteeToken.text = RendezvousStore.giteeToken;
        _tokenPlatform = RendezvousStore.tokenPlatform;
      });
    });
    _tokenFocus.addListener(() {
      if (!_tokenFocus.hasFocus) return;
      final len = _giteeToken.text.length;
      if (len > 0) {
        _giteeToken.selection = TextSelection(baseOffset: 0, extentOffset: len);
      }
    });
    DshHosts.load().then((hosts) {
      if (!mounted) return;
      setState(() {
        _hosts = hosts;
        // 有历史主机（一台或多台）时默认全收起：主机卡已经在上面把「连哪台」
        // 说完，下面的会合/配置码/手动填写都是低频入口。
        if (hosts.isNotEmpty && !_openTouched) _open = null;
      });
    });
  }

  @override
  void dispose() {
    // 页面被替换时（自动连接成功）面板必须跟着走，见 _progressSheet 注释。
    unawaited(_progressSheet?.close() ?? Future<void>.value());
    _host.dispose();
    _code.dispose();
    _config.dispose();
    _giteeToken.dispose();
    _tokenFocus.dispose();
    super.dispose();
  }

  /// 建网关并进入聊天；成功即记录主机（幂等）。
  ///
  /// [host] 有值时保留它的候选地址表与 id（IKX5KQ：换地址连同一个主机
  /// 不能多出一行历史记录），并把本次成功地址记为 preferredEndpoint。
  Future<void> _enterWith(
    GatewayClient gateway,
    String baseUrl, {
    String? token,
    DshHost? host,
  }) async {
    final savedToken = token ?? gateway.token ?? '';
    await DshCredentials.save(baseUrl: baseUrl, token: savedToken);
    await DshHosts.upsert(
      DshHost(
        id: host?.id ?? DshHost.stableId(baseUrl),
        displayName: host?.displayName ?? 'DSH Bridge',
        baseUrl: baseUrl,
        token: savedToken.isEmpty ? null : savedToken,
        lastUsedAt: DateTime.now().millisecondsSinceEpoch,
        endpoints: host?.candidates ?? const [],
        preferredEndpoint: baseUrl,
        rendezvousPath: host?.rendezvousPath,
        irohTicket: host?.irohTicket,
      ),
    );
    if (!mounted) return;
    widget.onReady(gateway, host);
  }

  Future<void> _connect() async {
    final host = _host.text.trim().replaceAll(RegExp(r'/+$'), '');
    final code = _code.text.trim();
    if (host.isEmpty || code.isEmpty) {
      setState(() => _error = L10n.tr('sessions.s22'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _failedHost = null;
    });
    final gateway = GatewayClient(baseUrl: host);
    try {
      await gateway.pair(
        code: code,
        newDeviceId: _deviceId,
        name: DshDevice.displayName,
      );
      await _enterWith(gateway, host);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failedHost = null;
        _error = L10n.tr('sessions.s23', {'error': '$e'});
      });
    }
  }

  /// 一行短码入场：多候选先探活择优，再在选中的地址上配对（配对码一次性）。
  Future<void> _pairWithLink(PairingLink link) async {
    setState(() {
      _busy = true;
      _error = null;
      _failedHost = null;
      _probeNote = link.endpoints.length > 1
          ? L10n.tr('sessions.s24', {'count': link.endpoints.length})
          : null;
    });
    final draft = DshHost(
      id: DshHost.stableId(link.baseUrl),
      displayName: 'DSH Bridge',
      baseUrl: link.baseUrl,
      endpoints: link.endpoints,
      preferredEndpoint: link.baseUrl,
      lastUsedAt: 0,
    );
    try {
      final r =
          await pairHost(
            draft,
            code: link.code,
            deviceId: _deviceId,
            deviceName: DshDevice.displayName,
            onProgress: _onProgress,
          ).timeout(
            _connectBudget,
            onTimeout: () =>
                throw HostConnectException(L10n.tr('sessions.s25')),
          );
      if (!mounted) {
        r.gateway.dispose();
        return;
      }
      setState(() => _probeNote = r.note);
      await _enterWith(r.gateway, r.gateway.baseUrl, host: r.host);
    } on HostConnectException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
        _probeNote = e.note.isEmpty ? null : e.note;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = L10n.tr('sessions.s23', {'error': '$e'});
      });
    }
  }

  /// 历史主机直连（有 token 才显示；失败给显式反馈——手动点击
  /// 不同于静默自动连接）。失败时记下该主机，供「删除失效记录」入口。
  Future<void> _connectHost(DshHost host) async {
    if (host.token == null || host.token!.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _failedHost = null;
      _probeNote = null;
    });
    final sheet = ConnectProgressHost(
      context,
      c,
      hostName: host.displayName.isEmpty
          ? L10n.tr('sessions.s26')
          : host.displayName,
      title: L10n.tr('sessions.s169'),
    )..open();
    _progressSheet = sheet;
    final progress = sheet.progress;
    try {
      // 候选表探活择优 + 失败换下一条（IKX5KQ）；单地址老码行为不变。
      final r =
          await connectHost(
            host,
            onProgress: _onProgress,
            onPhase: progress.go,
          ).timeout(
            _connectBudget,
            onTimeout: () =>
                throw HostConnectException(L10n.tr('sessions.s27')),
          );
      if (!mounted) {
        r.gateway.dispose();
        await sheet.close();
        return;
      }
      setState(() => _probeNote = r.note);
      progress.go(ConnectPhase.loadWorkspace);
      // 成功判据：拿到服务端桥版本才算连上（用户 2026-12-16 口径）。
      // 读不到抛异常 → 面板留在失败态并显示原因，不靠定时消失。
      final version = await requireBridgeVersion(r.gateway.baseUrl);
      progress.setVersionLine(L10n.tr('shell.s2', {'v': version}));
      progress.allDone();
      // 版本读到即收面板，不用时间卡。
      await sheet.close();
      if (!mounted) {
        r.gateway.dispose();
        return;
      }
      await _enterWith(
        r.gateway,
        r.gateway.baseUrl,
        token: host.token,
        host: r.host,
      );
    } on HostConnectException catch (e) {
      progress.fail(e);
      // 失败面板留着显示原因，用户点 X 才关。
      if (!mounted) {
        await sheet.close();
        return;
      }
      setState(() {
        _busy = false;
        _failedHost = host;
        _error = L10n.tr('sessions.s28', {'message': e.message});
        _probeNote = e.note.isEmpty ? L10n.tr('sessions.s29') : e.note;
      });
    } on Object catch (e) {
      progress.fail(e);
      if (!mounted) {
        await sheet.close();
        return;
      }
      setState(() {
        _busy = false;
        _failedHost = host;
        _error = L10n.tr('sessions.s30', {'error': '$e'});
      });
    }
  }

  /// 会合发现、本机还没有令牌的桥：弹连接进度面板，在其中完成探活→配对→连接。
  ///
  /// 探测通不通、失败诊断都在面板里反馈（用户 2026-12-16 口径，issue IL3H6Q），
  /// 登录页不再做探活、也不写 `_error`。底层走 `pairDiscoveredBridge`，与历史主机
  /// 直连共用同一条探活/握手实现，只是入口从「已有 token」换成「autoPairKey」。
  Future<void> _connectDiscovered(GiteeDiscovery found) async {
    if (!mounted) return;
    final sheet = ConnectProgressHost(
      context,
      c,
      hostName: found.deviceName.isEmpty
          ? L10n.tr('sessions.s26')
          : found.deviceName,
      title: L10n.tr('sessions.s169'),
    )..open();
    _progressSheet = sheet;
    final progress = sheet.progress;
    setState(() {
      _busy = true;
      _error = null;
      _failedHost = null;
      _probeNote = null;
    });
    try {
      final r = await pairDiscoveredBridge(
        found,
        onProgress: _onProgress,
        onPhase: progress.go,
      ).timeout(
        _connectBudget,
        onTimeout: () =>
            throw HostConnectException(L10n.tr('sessions.s27')),
      );
      if (!mounted) {
        r.gateway.dispose();
        await sheet.close();
        return;
      }
      setState(() => _probeNote = r.note);
      progress.go(ConnectPhase.loadWorkspace);
      // 成功判据：拿到服务端桥版本；读不到就是失败，面板留着显示原因。
      final version = await requireBridgeVersion(r.gateway.baseUrl);
      progress.setVersionLine(L10n.tr('shell.s2', {'v': version}));
      progress.allDone();
      await sheet.close();
      if (!mounted) {
        r.gateway.dispose();
        return;
      }
      await _enterWith(
        r.gateway,
        r.gateway.baseUrl,
        token: r.host.token,
        host: r.host,
      );
    } on Object catch (e) {
      // 失败留在面板里（progress.fail），不自动关；登录页不再写 _error。
      progress.fail(e);
      if (!mounted) {
        await sheet.close();
        return;
      }
      setState(() {
        _busy = false;
        _failedHost = null;
        _error = null;
        _probeNote = null;
      });
    }
  }

  /// 删除单条历史主机（二次确认，避免误触）。刷新内存列表与错误提示。
  Future<void> _confirmRemove(DshHost host) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L10n.tr('sessions.s31')),
        content: Text('${host.displayName}\n${host.baseUrl}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            style: TextButton.styleFrom(foregroundColor: c.brand),
            child: Text(L10n.tr('sessions.s15')),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: c.brand),
            child: Text(L10n.tr('sessions.s32')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await DshHosts.remove(host);
    // 删掉的若正是「一次配对，此后自动连接」当前凭证，顺手清掉，
    // 避免下次启动仍拿过期 token 静默直连失败。
    if (DshCredentials.baseUrl == host.baseUrl) {
      await DshCredentials.clear();
    }
    final hosts = await DshHosts.load();
    if (!mounted) return;
    setState(() {
      _hosts = hosts;
      if (_failedHost?.baseUrl == host.baseUrl) {
        _failedHost = null;
        _error = null;
      }
    });
  }

  /// 导入配置文本：`DSH1:…` 长码直接连（有 token）或填表；`<地址>#<配对码>`
  /// 短码自动拆进地址与配对码两格并立即配对（桥 `/remote tunnel` 的回复形状）。
  Future<void> _importConfig() async {
    if (_busy) return;
    final text = _config.text;
    final link = parsePairingLink(text);
    if (link != null) {
      _host.text = link.baseUrl;
      _code.text = link.code;
      setState(() {
        _error = null;
        _open = _ConnectSection.manual;
      });
      await _pairWithLink(link);
      return;
    }
    final host = decodeDsh1(text);
    if (host == null) {
      setState(() => _error = L10n.tr('sessions.s33'));
      return;
    }
    setState(() => _error = null);
    if (host.token != null && host.token!.isNotEmpty) {
      // 连整个 host（含 endpoints 候选表），不要只挑 baseUrl。
      await _connectHost(host);
    } else {
      // 无 token：只有地址，填进手动配对表单并展开它。
      _host.text = host.baseUrl;
      setState(() => _open = _ConnectSection.manual);
    }
  }

  /// 多服务端：让用户从该账号下的桥里挑一台。返回 null 表示取消。
  Future<GiteeDiscovery?> _pickRendezvousHost(
    List<GiteeDiscovery> hosts,
  ) async {
    return showModalBottomSheet<GiteeDiscovery>(
      context: context,
      backgroundColor: c.bgLayer1,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(0, 4, 0, 12),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
              child: Text(
                L10n.tr('sessions.s36', {'count': hosts.length}),
                style: TextStyle(
                  fontSize: DsTypography.h4.fontSize,
                  fontWeight: FontWeight.w600,
                  color: c.labelPrimary,
                ),
              ),
            ),
            for (final h in hosts)
              ListTile(
                leading: Icon(Icons.dns_outlined, color: c.labelSecondary),
                title: Text(
                  h.deviceName.isEmpty ? 'DSH Bridge' : h.deviceName,
                  style: TextStyle(color: c.labelPrimary),
                ),
                subtitle: Text(
                  [
                    if (h.bridgeVersion.isNotEmpty)
                      L10n.tr('sessions.s37', {'version': h.bridgeVersion}),
                    L10n.tr('sessions.s38', {'count': h.addresses.length}),
                    if (h.updatedAt.length >= 16)
                      h.updatedAt.substring(0, 16).replaceFirst('T', ' '),
                  ].join(' · '),
                  style: TextStyle(color: c.labelSecondary),
                ),
                trailing: h.irohTicket != null
                    ? Icon(Icons.bolt, size: 18, color: c.labelSecondary)
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(h),
              ),
          ],
        ),
      ),
    );
  }

  /// 用同一个 Gitee 账号自动拉地址：登录 → 读私有仓库 `state.json`。
  /// 首次仍要配对一次（桥面板的配对码），之后地址变了自动跟上。
  Future<void> _giteeDiscover() => _discoverConnect(useToken: false);

  Future<void> _giteeTokenConnect() =>
      _discoverConnect(useToken: true, platform: _tokenPlatform);

  /// 会合服务的两条路二选一：[useToken] 为真用粘贴的令牌直接读
  /// 私有会合仓库（[platform] 决定 Gitee/GitHub/AtomGit 的 API 与鉴权头）；
  /// 否则走 Gitee 账号 OAuth 授权（仅 Gitee）。
  Future<void> _discoverConnect({
    required bool useToken,
    RendezvousPlatform platform = RendezvousPlatform.gitee,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _probeNote = L10n.tr(useToken ? 'sessions.s39' : 'sessions.s40');
    });
    try {
      late final List<GiteeDiscovery> foundHosts;
      if (useToken) {
        foundHosts = await loginWithGiteeTokenHosts(
          _giteeToken.text,
          platform: platform,
        );
        await RendezvousStore.saveToken(
          _giteeToken.text.trim(),
          platform: platform,
        );
      } else {
        final saved = await GiteeAccountStore.load();
        if (saved == null) {
          await giteeLogin();
        }
        if (!mounted) return;
        setState(() => _probeNote = L10n.tr('sessions.s41'));
        foundHosts = await discoverRendezvousHosts();
      }
      if (!mounted) return;
      // 同一个 Gitee 账号下可能有多台桥：列出名字/版本让用户挑，别默认连最近的
      // 那台（另一台才是他要的时，自动选等于替他做错决定）。
      final GiteeDiscovery found;
      if (foundHosts.length > 1) {
        final picked = await _pickRendezvousHost(foundHosts);
        if (!mounted) return;
        if (picked == null) {
          setState(() {
            _busy = false;
            _probeNote = null;
          });
          return;
        }
        found = picked;
        setState(
          () =>
              _probeNote = L10n.tr('sessions.s42', {'name': found.deviceName}),
        );
      } else {
        found = foundHosts.first;
      }
      final firstAddress = found.addresses.isEmpty ? '' : found.addresses.first;
      if (firstAddress.isNotEmpty) _host.text = firstAddress;
      // 只有**同一台**桥的历史记录才能复用它的令牌：多服务端时拿别的桥的
      // 令牌去连这一台，必然 401「配对令牌已失效」（真机踩过）。按清单路径认，
      // 老记录没有路径时只在「账号下只有一台」的情况下复用。
      final withToken = _hosts
          .where((h) => (h.token ?? '').isNotEmpty)
          .toList();
      DshHost? saved;
      for (final h in withToken) {
        if (h.rendezvousPath != null &&
            h.rendezvousPath == found.manifestPath) {
          saved = h;
          break;
        }
      }
      if (saved == null &&
          withToken.length == 1 &&
          (found.manifestPath == null ||
              found.manifestPath == 'state.json' ||
              withToken.first.rendezvousPath == null)) {
        saved = withToken.first;
      }
      if (saved != null) {
        final fallbackBase = firstAddress.isNotEmpty
            ? firstAddress
            : saved.baseUrl;
        final merged = DshHost(
          id: saved.id,
          displayName: found.deviceName.isNotEmpty
              ? found.deviceName
              : saved.displayName,
          baseUrl: fallbackBase,
          token: saved.token,
          lastUsedAt: saved.lastUsedAt,
          endpoints: [
            ...found.addresses,
            ...saved.candidates.where((c) => !found.addresses.contains(c)),
          ],
          preferredEndpoint: fallbackBase,
          rendezvousPath: found.manifestPath ?? saved.rendezvousPath,
          irohTicket: found.irohTicket ?? saved.irohTicket,
        );
        await _connectHost(merged);
      } else {
        // 无本机令牌：探活+配对+失败反馈全交给连接进度面板（issue IL3H6Q），
        // 登录页不再自己探活、也不在登录页显示「都不通」的错误。
        await _connectDiscovered(found);
      }
    } on GiteeAccountException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _probeNote = null;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final savedHosts = _hosts.where((h) => (h.token ?? '').isNotEmpty).toList();
    return Scaffold(
      backgroundColor: c.bgBase,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 32),
              Text(
                L10n.tr('sessions.s47'),
                textAlign: TextAlign.center,
                style: DsTypography.pageTitle.copyWith(
                  fontSize: 20,
                  color: c.labelPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                L10n.tr('sessions.s48'),
                textAlign: TextAlign.center,
                style: DsTypography.small.copyWith(color: c.labelTertiary),
              ),
              const SizedBox(height: 8),
              DsLanguageDropdown(colors: c),
              const SizedBox(height: 12),
              // 比扬云虚拟网（可选）：建 TUN 后桥的 100.64.x.x 会作为虚拟网候选
              // 被现有择优体系探活。不放进 _ConnectSection 三分类里，避免改动
              // 「一次只展开一类」的既有交互。
              _beyondEntry(),
              const SizedBox(height: 16),
              if (savedHosts.isNotEmpty) ...[
                Text(
                  L10n.tr('sessions.s49'),
                  style: DsTypography.smallStrong.copyWith(
                    color: c.labelSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                for (final h in savedHosts)
                  _HostCard(
                    host: h,
                    colors: c,
                    busy: _busy,
                    onTap: () => _connectHost(h),
                    onRemove: () => _confirmRemove(h),
                  ),
                const SizedBox(height: 12),
              ],
              _sectionHeader(
                _ConnectSection.rendezvous,
                Icons.cloud_sync_outlined,
                L10n.tr('sessions.s50'),
                L10n.tr('sessions.s51'),
              ),
              if (_open == _ConnectSection.rendezvous)
                _sectionBody([
                  // 私人令牌登录置顶（用户 2026-12-16 定，issue IL3H0C）：
                  // 三平台都能用；Gitee 账号 OAuth 授权退到下方折叠块、默认收起。
                  _hintLine(L10n.tr('sessions.s165')),
                  const SizedBox(height: 6),
                  _platformSelector(),
                  const SizedBox(height: 10),
                  _field(
                    controller: _giteeToken,
                    hint: L10n.tr(
                      'sessions.s166',
                      {'platform': _tokenPlatform.label},
                    ),
                    obscure: true,
                    focusNode: _tokenFocus,
                  ),
                  const SizedBox(height: 10),
                  _actionButton(L10n.tr('sessions.s55'), _giteeTokenConnect),
                  const SizedBox(height: 6),
                  _hintLine(L10n.tr('sessions.s56') + L10n.tr('sessions.s57')),
                  const SizedBox(height: 6),
                  _hintLine(L10n.tr('sessions.s167')),
                  const SizedBox(height: 12),
                  _orDivider(),
                  const SizedBox(height: 8),
                  // Gitee 账号授权折叠入口：默认收起，点开才显示按钮与说明。
                  InkWell(
                    onTap: () => setState(() => _oauthExpanded = !_oauthExpanded),
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        children: [
                          Icon(
                            _oauthExpanded ? Icons.expand_less : Icons.expand_more,
                            size: 20,
                            color: c.labelTertiary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              L10n.tr('sessions.s168'),
                              style: DsTypography.caption.copyWith(
                                color: c.labelSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_oauthExpanded) ...[
                    const SizedBox(height: 6),
                    FilledButton.icon(
                      onPressed: _busy ? null : _giteeDiscover,
                      icon: const Icon(Icons.account_circle_outlined, size: 20),
                      label: Text(L10n.tr('sessions.s52')),
                      style: _buttonStyle(),
                    ),
                    const SizedBox(height: 6),
                    _hintLine(L10n.tr('sessions.s53')),
                  ],
                ]),
              _sectionHeader(
                _ConnectSection.configCode,
                Icons.qr_code_2,
                L10n.tr('sessions.s58'),
                L10n.tr('sessions.s59'),
              ),
              if (_open == _ConnectSection.configCode)
                _sectionBody([
                  _field(
                    controller: _config,
                    hint: L10n.tr('sessions.s60'),
                    maxLines: 3,
                    monospace: true,
                  ),
                  const SizedBox(height: 10),
                  _actionButton(L10n.tr('sessions.s61'), _importConfig),
                ]),
              _sectionHeader(
                _ConnectSection.manual,
                Icons.edit_note_outlined,
                L10n.tr('sessions.s62'),
                L10n.tr('sessions.s63'),
              ),
              if (_open == _ConnectSection.manual)
                _sectionBody([
                  _field(controller: _host, hint: L10n.tr('sessions.s64')),
                  const SizedBox(height: 10),
                  _field(controller: _code, hint: L10n.tr('sessions.s65')),
                  const SizedBox(height: 12),
                  _actionButton(L10n.tr('sessions.s66'), _connect),
                ]),
              if (_busy || _probeNote != null || _error != null) ...[
                const SizedBox(height: 16),
                _statusBlock(),
              ],
              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    );
  }

  /// 分类标题：整行可点，图标 + 标题 + 一行说明 + 展开箭头。
  /// 比扬云虚拟网入口（独立入口，不占 _ConnectSection 的三分类）。
  ///
  /// 显示当前连接状态，点击进入 BeyondPage 配置账号/连接/断开。
  Widget _beyondEntry() {
    return AnimatedBuilder(
      animation: BeyondService.instance,
      builder: (context, _) {
        final st = BeyondService.instance.state;
        final connected = st.status == BeyondStatus.connected;
        return InkWell(
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => BeyondPage(colors: c),
            ),
          ),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: c.bgLayer1,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  connected ? Icons.vpn_lock : Icons.vpn_lock_outlined,
                  size: 20,
                  color: connected ? c.chatStatusOk : c.brand,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        L10n.tr('beyond.s10'),
                        style: DsTypography.baseStrong.copyWith(
                          color: c.labelPrimary,
                        ),
                      ),
                      Text(
                        connected
                            ? '${L10n.tr('beyond.s19')}${st.tunnelIp}'
                            : L10n.tr('beyond.s11'),
                        style: DsTypography.caption.copyWith(
                          color: c.labelTertiary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, size: 20, color: c.labelTertiary),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _sectionHeader(
    _ConnectSection section,
    IconData icon,
    String title,
    String hint,
  ) {
    final open = _open == section;
    return InkWell(
      onTap: () => setState(() {
        _openTouched = true;
        _open = open ? null : section;
      }),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.borderL2)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: c.brand),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: DsTypography.baseStrong.copyWith(
                      color: c.labelPrimary,
                    ),
                  ),
                  Text(
                    hint,
                    style: DsTypography.caption.copyWith(
                      color: c.labelTertiary,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              open ? Icons.expand_less : Icons.expand_more,
              size: 22,
              color: c.labelTertiary,
            ),
          ],
        ),
      ),
    );
  }

  /// 一行灰色小字说明（字号/颜色走 token）。
  Widget _hintLine(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        text,
        style: DsTypography.caption.copyWith(
          color: c.labelTertiary,
          height: 1.45,
        ),
      ),
    );
  }

  /// 两条路之间的「或」分隔线。
  Widget _orDivider() {
    return Row(
      children: [
        Expanded(child: Divider(color: c.borderL2, height: 1)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            L10n.tr('sessions.s67'),
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
          ),
        ),
        Expanded(child: Divider(color: c.borderL2, height: 1)),
      ],
    );
  }

  Widget _sectionBody(List<Widget> children) {
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8, left: 4, right: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  /// 所有输入框同一套可见描边（用户 2026-12-07：支持输入的框都要有边框）。
  Widget _field({
    required TextEditingController controller,
    required String hint,
    bool obscure = false,
    int maxLines = 1,
    bool monospace = false,
    FocusNode? focusNode,
  }) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: c.inputBorder),
    );
    return TextField(
      controller: controller,
      focusNode: focusNode,
      obscureText: obscure,
      maxLines: obscure ? 1 : maxLines,
      // 软键盘弹出时把聚焦框滚到键盘上方，并留出下方按钮的位置
      // （默认 scrollPadding 只有 20，按钮会被键盘盖住）。
      scrollPadding: const EdgeInsets.only(top: 24, bottom: 140),
      style: (monospace ? DsTypography.inlineCode : DsTypography.base).copyWith(
        color: c.labelPrimary,
      ),
      cursorColor: c.brand,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: DsTypography.inputPlaceholder.copyWith(
          color: c.labelTertiary,
        ),
        filled: true,
        fillColor: c.inputFill,
        border: border,
        enabledBorder: border,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: c.brand, width: 1.4),
        ),
        contentPadding: EdgeInsets.symmetric(
          horizontal: 14,
          vertical: maxLines > 1 ? 12 : 14,
        ),
      ),
    );
  }

  /// 令牌连接的三平台选择框：沿用输入框同一套填充/描边样式，不引入新 token。
  Widget _platformSelector() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: c.inputFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.inputBorder),
      ),
      child: DropdownButton<RendezvousPlatform>(
        value: _tokenPlatform,
        isExpanded: true,
        underline: const SizedBox.shrink(),
        onChanged: _busy
            ? null
            : (value) {
                if (value == null) return;
                setState(() => _tokenPlatform = value);
              },
        items: [
          for (final p in RendezvousPlatform.values)
            DropdownMenuItem<RendezvousPlatform>(
              value: p,
              child: Text(
                p.label,
                style: DsTypography.base.copyWith(color: c.labelPrimary),
              ),
            ),
        ],
      ),
    );
  }

  /// 统一按钮样式：全部品牌实心色（用户 2026-12-07：按钮统一一个颜色）。
  ButtonStyle _buttonStyle() => FilledButton.styleFrom(
    backgroundColor: c.brand,
    foregroundColor: c.onBrand,
    disabledBackgroundColor: c.brand.withValues(alpha: 0.45),
    disabledForegroundColor: c.onBrand,
    minimumSize: const Size.fromHeight(46),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  );

  Widget _actionButton(String label, VoidCallback action) {
    return FilledButton(
      onPressed: _busy ? null : action,
      style: _buttonStyle(),
      child: Text(
        label,
        style: DsTypography.baseStrong.copyWith(color: c.onBrand),
      ),
    );
  }

  Widget _statusBlock() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy && _probeNote == null)
          Row(
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: c.brand,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                L10n.tr('sessions.s68'),
                style: DsTypography.small.copyWith(color: c.labelTertiary),
              ),
            ],
          ),
        if (_probeNote != null)
          Text(
            _probeNote!,
            style: DsTypography.small.copyWith(color: c.labelTertiary),
          ),
        if (_error != null) ...[
          if (_probeNote != null) const SizedBox(height: 6),
          Text(_error!, style: DsTypography.small.copyWith(color: c.danger)),
          if (_failedHost != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _confirmRemove(_failedHost!),
                icon: Icon(Icons.delete_outline, size: 16, color: c.danger),
                label: Text(
                  L10n.tr('sessions.s69'),
                  style: DsTypography.small.copyWith(color: c.danger),
                ),
              ),
            ),
        ],
      ],
    );
  }
}

/// 历史主机卡片：显示名 + 地址，点击直连；右侧独立删除按钮可移除过期/失效记录。
class _HostCard extends StatelessWidget {
  const _HostCard({
    required this.host,
    required this.colors,
    required this.busy,
    required this.onTap,
    required this.onRemove,
  });

  final DshHost host;
  final DsColors colors;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: c.inputFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.borderL2),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: busy ? null : onTap,
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Icon(Icons.computer_outlined, size: 20, color: c.brand),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            host.displayName,
                            style: DsTypography.base.copyWith(
                              color: c.labelPrimary,
                            ),
                          ),
                          Text(
                            host.baseUrl,
                            style: DsTypography.small.copyWith(
                              color: c.labelTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, size: 20, color: c.labelTertiary),
                  ],
                ),
              ),
            ),
          ),
          // 删除按钮独立命中区，不与「点击直连」争夺 onTap（避免误连）。
          IconButton(
            onPressed: busy ? null : onRemove,
            icon: Icon(Icons.delete_outline, size: 20, color: c.labelTertiary),
            tooltip: L10n.tr('sessions.s70'),
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.only(right: 8),
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          ),
        ],
      ),
    );
  }
}
