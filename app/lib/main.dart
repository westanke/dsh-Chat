/// DSH Chat — Flutter client for dsh-remote-bridge。
/// 入口：浅色主题（官方默认白底），未连接 → 连接页；配对成功 → 聊天页。
///
/// 应用内主题三档与字号缩放由 design/app_settings.dart 的 appSettings 驱动，
/// 位于 MaterialApp 之上（宪法 §4/§8：改样式先改 docs/design-tokens.md）。
library;

// 2026-11-15 Flutter 3.50 拆包迁移：Material/Cupertino 组件与全局本地化
// 移入 material_ui / cupertino_ui 独立包；flutter/widgets 与 Widgets 本地化
// 仍在 flutter_localizations（hide 掉与上面两个包重名的 delegate）。
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations, GlobalCupertinoLocalizations;
import 'package:material_ui/material_ui.dart';

import 'dart:async';

import 'bridge/credentials.dart';
import 'bridge/device.dart';
import 'bridge/device_tools_binder.dart';
import 'bridge/device_tools_controller.dart';
import 'bridge/asset_cache.dart';
import 'bridge/beyond_service.dart';
import 'bridge/bridge_version.dart';
import 'bridge/dlog.dart';
import 'bridge/error_capture.dart';
import 'bridge/gateway.dart';
import 'bridge/gitee_account.dart';
import 'bridge/host_connect.dart';
import 'bridge/hosts.dart';
import 'bridge/rendezvous.dart';
import 'bridge/notify.dart';
import 'design/app_settings.dart';
import 'design/tokens.dart';
import 'ui/perf_probe.dart';
import 'ui/chat_page.dart';
import 'ui/chat_state.dart';
import 'ui/connect_page.dart';
import 'ui/connect_progress.dart';
import 'ui/consent_gate.dart';
import 'ui/host_picker.dart';
import 'ui/notify_prefs.dart';
import 'ui/notify_watcher.dart';
import 'ui/update_prompt.dart';
import 'design/l10n.dart';
import 'ui/settings_page.dart';

Future<void> main() async {
  // MethodChannel 依赖 ServicesBinding；必须先初始化绑定再读设备信息。
  WidgetsFlutterBinding.ensureInitialized();
  // 先读原生设备信息（时区 + 沙盒私有目录）：文件日志要落在 app 私有目录，
  // 鸿蒙端只有原生能给出绝对路径（DshDevice.filesDir）。
  await DshDevice.init();
  DshLog.init(DshLog.resolvePath(filesDir: DshDevice.filesDir));
  // release 包出错时默认只剩一块灰（#C4C4C4），异常本身被吞掉。装上钩子：
  // 异常写进 dsh.log（设置页可读），错误块上也画出摘要。必须在 runApp 之前。
  ErrorCapture.install();
  // 正文图片磁盘缓存落在同一个私有目录下（asset_cache/）；拿不到 filesDir
  // 时为 null，取图退化为分层直取。Android 原生通道不实现 filesDir，
  // 用与 DshLog 相同的私有目录兜底（否则缓存永远显示「未启用」）。
  final assetFilesDir =
      DshDevice.filesDir ??
      (defaultTargetPlatform == TargetPlatform.android
          ? DshLog.androidFilesDir
          : null);
  AssetCache.init(filesDir: assetFilesDir);
  // 偏好异步加载（失败保留默认，绝不让聊天页起不来）；load() 末尾 notifyListeners
  // 会触发这里的监听，把持久化的「诊断日志」开关同步给 DshLog.enabled。
  appSettings.addListener(_syncDiagLog);
  appSettings.addListener(_syncImageCache);
  AssetCache.enabled = appSettings.imageCache;
  appSettings.load();
  // 比扬云账号（可选能力）：异步恢复本地保存的账号，失败保留默认、不阻塞启动。
  BeyondService.instance.load();
  // 界面语言：先恢复三档偏好，再加载中英字典（asset 失败退化成键名，不阻塞启动）。
  await LocaleController.instance.load();
  await L10n.init();
  runApp(const DshChatApp());
  DsPerfProbe.start();
}

void _syncDiagLog() => DshLog.enabled = appSettings.diagLog;

void _syncImageCache() => AssetCache.enabled = appSettings.imageCache;

class DshChatApp extends StatelessWidget {
  const DshChatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([appSettings, LocaleController.instance]),
      builder: (context, _) => MaterialApp(
        title: 'DSH Chat',
        debugShowCheckedModeBanner: false,
        // 中文本地化（真机反馈 2026-11-04 第二轮 D）：不配 delegate 时
        // TextField 长按菜单（粘贴/选择）走默认英文。
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('zh'), Locale('en')],
        locale: LocaleController.instance.locale,
        theme: _theme(DsColors(false)),
        darkTheme: _theme(DsColors(true)),
        themeMode: _toThemeMode(appSettings.themeMode),
        builder: (context, child) {
          // 与系统字号相乘而非覆盖（对齐 companion ui/theme/AppFontScale.kt）：
          // 读的是 View 提供的原始 MediaQuery，再向下覆盖 textScaler。
          final mq = MediaQuery.of(context);
          final scale = appSettings.effectiveFontScale;
          final scaler = scale == 1.0
              ? mq.textScaler
              : AppFontScaler(mq.textScaler, scale);
          return MediaQuery(
            data: mq.copyWith(textScaler: scaler),
            child: child!,
          );
        },
        // 首次启动的隐私政策/用户协议门禁：同意前不构建 _AppRoot，
        // 因而不会触发自动连接与更新检查（鸿蒙 50104 §7.5 的同意前不得联网）。
        home: ConsentGate(
          builder: (context) {
            final dark = Theme.of(context).brightness == Brightness.dark;
            return _AppRoot(colors: DsColors(dark));
          },
        ),
      ),
    );
  }

  ThemeMode _toThemeMode(AppThemeMode m) => switch (m) {
    AppThemeMode.system => ThemeMode.system,
    AppThemeMode.light => ThemeMode.light,
    AppThemeMode.dark => ThemeMode.dark,
  };

  /// 官方配色：浅/深两套 semantic alias 全部来自 DsColors。
  ThemeData _theme(DsColors c) {
    final brand = c.brand;
    return ThemeData(
      useMaterial3: true,
      brightness: c.dark ? Brightness.dark : Brightness.light,
      scaffoldBackgroundColor: c.bgBase,
      colorScheme: ColorScheme.fromSeed(
        seedColor: brand,
        brightness: c.dark ? Brightness.dark : Brightness.light,
      ).copyWith(primary: brand, surface: c.bgBase),
      appBarTheme: AppBarTheme(backgroundColor: c.bgBase, elevation: 0),
    );
  }
}

class _AppRoot extends StatefulWidget {
  const _AppRoot({required this.colors});

  final DsColors colors;

  @override
  State<_AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<_AppRoot> {
  GatewayClient? _gateway;
  DeviceToolsBinder? _deviceTools;
  ChatState? _chatState;

  // 系统通知（对齐 dsh-go）：监听网关事件弹通知，点通知跳回对应会话。
  NotifyWatcher? _notifyWatcher;
  StreamSubscription<void>? _tapSub;
  String? _pendingNotifySession; // 未连接/未就绪时先记下要跳的会话

  @override
  void initState() {
    super.initState();
    _autoConnect();
    _initNotifications();
    // 启动即查更新（需求 2026-11-22 第 3 项）：有新版弹「是否下载」。
    // 放到首帧之后，等 Navigator 就绪；网络失败/版本读不到静默跳过。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) checkUpdateOnLaunch(context);
    });
  }

  /// 启动即读原生时区 + 恢复凭证；有 token 就直连（一次配对，此后自动连接）。
  ///
  /// 原生设备信息（时区 / 沙盒目录）在 main() 里已读过一次，这里不再重复
  /// 调通道（省一次 MethodChannel 往返）。
  Future<void> _autoConnect() async {
    await DshCredentials.load();
    // 会合服务的仓库坐标与上次地址在启动时一并恢复；拉取失败不影响直连。
    await RendezvousStore.load();
    final base = DshCredentials.baseUrl;
    final token = DshCredentials.token;
    if (base == null || base.isEmpty || token == null || token.isEmpty) return;
    // 导入时留了候选表（IKX5KQ）：启动也先探活择优，在家走 LAN、在外走隧道。
    final hosts = await DshHosts.load();
    DshHost? host;
    for (final h in hosts) {
      if (h.id == DshHost.stableId(base) || h.candidates.contains(base)) {
        host = h;
        break;
      }
    }
    try {
      if (host != null) {
        final r = await connectHost(host.copyWith(token: token));
        if (!mounted) {
          r.gateway.dispose();
          return;
        }
        _onReady(r.gateway, host: r.host);
        return;
      }
      final gateway = GatewayClient(baseUrl: base)..token = token;
      await gateway.connect();
      if (!mounted) return;
      _onReady(gateway);
    } catch (_) {
      // 静默回连接页（凭证可能被吊销 4001），用户重新配对即可。
    }
  }

  void _onReady(GatewayClient gateway, {DshHost? host}) {
    // 手机能力（device-tools）：每次网关就绪都重建——租约按连接记，重连必须重新登记。
    // 没有原生实现的平台（桌面/iOS 未做）由 binder 自己降级，不登记也不报错。
    _deviceTools?.dispose();
    final binder = DeviceToolsBinder(
      gateway: gateway,
      controller: DeviceToolsController(gateway: gateway),
    );
    _deviceTools = binder;
    unawaited(binder.start());
    final state = ChatState(gateway)..deviceTools = binder;
    final hostName = host?.displayName.trim() ?? '';
    if (hostName.isNotEmpty) state.hostLabel = hostName;
    _notifyWatcher?.dispose();
    _notifyWatcher = NotifyWatcher(state)
      ..onOpenSession = (sid) => state.openSessionById(sid);
    setState(() {
      _gateway = gateway;
      _chatState = state;
    });
    final pending = _pendingNotifySession;
    if (pending != null) {
      _pendingNotifySession = null;
      unawaited(state.openSessionById(pending));
    }
  }

  /// 通知：建通道 + 读偏好 + 监听点击（冷启动那次从 takeLaunchTap 取）。
  Future<void> _initNotifications() async {
    DshNotify.init();
    await NotifyPrefs.instance.load();
    unawaited(DshNotify.ensureChannels());
    _tapSub = DshNotify.taps.listen(_onNotifyTap);
    final launch = await DshNotify.takeLaunchTap();
    if (launch != null) _onNotifyTap(launch);
  }

  void _onNotifyTap(Map<Object?, Object?> payload) {
    final sid = payload['sessionId'];
    if (sid is! String || sid.isEmpty) return;
    final state = _chatState;
    if (state == null) {
      _pendingNotifySession = sid; // 连接还没就绪，等 _onReady 再跳
      return;
    }
    unawaited(state.openSessionById(sid));
  }

  /// 抽屉「切换主机」：本机已配对的主机 + 账号下发现但还没配对的桥，点一台换过去。
  Future<void> _openHosts() async {
    final hosts = await DshHosts.load();
    // 账号下发现的桥要一起列：只列本地记录的话，刚在连接页发现第二台，
    // 抽屉里却看不见它（真机反馈「列表加载」）。
    var discovered = const <GiteeDiscovery>[];
    try {
      discovered = await discoverRendezvousHosts();
    } on Object {
      // 没登录 Gitee / 断网：只列本地已配对的主机，不打扰。
    }
    if (!mounted) return;
    final choice = await showHostPicker(
      context,
      colors: widget.colors,
      hosts: hosts,
      discovered: discovered,
      currentBaseUrl: _gateway?.baseUrl,
    );
    if (!mounted || choice == null) return;
    if (choice.add) {
      _openConnectPage();
      return;
    }
    if (choice.remove) {
      final host = choice.host;
      if (host == null) return;
      await DshHosts.remove(host);
      if (!mounted) return;
      unawaited(_openHosts());
      return;
    }
    final found = choice.discovered;
    if (found != null) {
      await _pairAndSwitch(found);
      return;
    }
    final host = choice.host;
    if (host == null) return;
    await _switchToHost(host);
  }

  /// 连上并替换当前连接：先让 ChatPage 绑上新状态，下一帧再拆旧的。
  ///
  /// 旧顺序是「先 dispose 旧的、再 setState」—— ChatPage 还挂着旧状态的监听，
  /// 旧网关也在同一帧被关掉，切换后界面空白/报错就出在这里。
  void _replaceConnection(GatewayClient gateway, {DshHost? host}) {
    final oldState = _chatState;
    final oldGateway = _gateway;
    _onReady(gateway, host: host);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldState?.dispose();
      oldGateway?.dispose();
    });
  }

  /// 连一次主机并播出「四步进度」面板。
  ///
  /// 进度不是定时器猜的：`ConnectPhase` 由 `connectHost`/`pairDiscoveredBridge`
  /// 在探活、选中地址、握手、iroh 隧道处真实回调；最后一步「读取工作区」
  /// 以**读到服务端桥版本**为成功判据（用户 2026-12-16 口径），再拉会话。
  /// 面板不再靠固定延时消失：成功由版本读到驱动，失败留着显示原因等用户点 X。
  Future<void> _connectWithProgress(
    String hostName,
    Future<HostConnectResult> Function(ConnectPhaseSink onPhase) run, {
    String? title,
  }) async {
    final sheet = ConnectProgressHost(
      context,
      widget.colors,
      hostName: hostName,
      title: title,
    )..open();
    final progress = sheet.progress;
    try {
      // 兜底超时只是网络保护：超时会变成一条可见的失败原因，面板照样留着。
      final result = await run(progress.go).timeout(
        const Duration(seconds: 90),
        onTimeout: () => throw HostConnectException(L10n.tr('shell.s1')),
      );
      if (!mounted) {
        result.gateway.dispose();
        await sheet.close();
        return;
      }
      progress.go(ConnectPhase.loadWorkspace);
      // 成功判据：必须读到服务端桥版本。读不到抛异常 → 走下面的失败分支，
      // 面板停在失败态并显示原因；此时还没替换当前连接，不会出现
      // 「面板说失败、聊天页却已经切过去」的错位。
      final version = await requireBridgeVersion(result.gateway.baseUrl);
      progress.setVersionLine(L10n.tr('shell.s2', {'v': version}));
      _replaceConnection(result.gateway, host: result.host);
      try {
        // 会话列表是「读取工作区」这一步的内容，它卡住同样不该把面板拖住。
        final state = _chatState;
        if (state != null) {
          await state.loadSessions().timeout(const Duration(seconds: 12));
        }
      } on Object {
        // 会话拉失败不该把「已连上」判成失败：聊天页自身有重试入口。
      }
      if (!mounted) return;
      progress.allDone();
      // 版本读到即收面板，不用时间卡。
      await sheet.close();
    } on Object catch (e) {
      progress.fail(e);
      // 失败面板留在屏幕上（不自动关、不延时消失），用户点右上角 X 才走。
      if (!mounted) await sheet.close();
      rethrow;
    }
  }

  /// 账号下发现、本机还没配对的桥：自动配对 → 连上 → 替换当前连接。
  Future<void> _pairAndSwitch(GiteeDiscovery found) async {
    final name = found.deviceName.isEmpty
        ? L10n.tr('shell.s3')
        : found.deviceName;
    try {
      await _connectWithProgress(
        name,
        (onPhase) async {
          final r = await pairDiscoveredBridge(found, onPhase: onPhase);
          await DshCredentials.save(
            baseUrl: r.host.baseUrl,
            token: r.host.token ?? '',
          );
          await DshHosts.upsert(r.host);
          return r;
        },
        title: L10n.tr('sessions.s72'),
      );
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(L10n.tr('shell.s4', {'name': name, 'e': e}))),
      );
    }
  }

  /// 换一台主机：只认这台自己的令牌（拿当前那台的令牌去连另一台必然 4001）。
  Future<void> _switchToHost(DshHost host) async {
    final token = (host.token ?? '').trim();
    if (token.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(L10n.tr('shell.s5'))));
      _openConnectPage();
      return;
    }
    final name = host.displayName.isEmpty
        ? L10n.tr('shell.s6')
        : host.displayName;
    try {
      await _connectWithProgress(
        name,
        (onPhase) async {
          final r = await connectHost(
            host.copyWith(token: token),
            onPhase: onPhase,
          );
          await DshCredentials.save(baseUrl: r.host.baseUrl, token: token);
          await DshHosts.upsert(r.host);
          return r;
        },
        title: L10n.tr('sessions.s72'),
      );
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(L10n.tr('shell.s4', {'name': name, 'e': e}))),
      );
    }
  }

  /// 从主机列表进「添加主机」：配对成功后直接替换当前会话。
  void _openConnectPage() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeContext) => ConnectPage(
          colors: widget.colors,
          onReady: (gateway, host) {
            Navigator.of(routeContext).pop();
            _replaceConnection(gateway, host: host);
          },
        ),
      ),
    );
  }

  /// 从抽屉进入设置页；设置页只读展示 hello 帧里的连接/设备信息。
  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsPage(
          colors: widget.colors,
          gateway: _gateway,
          onDisconnect: _disconnect,
        ),
      ),
    );
  }

  /// 断开连接：关闭 WS、清内存态、清除本机配对并回连接页。
  /// 下次启动需重新输入配对码（与设置页按钮说明一致）。
  Future<void> _disconnect() async {
    await DshCredentials.clear();
    _chatState?.dispose();
    _gateway?.dispose();
    if (mounted) {
      setState(() {
        _gateway = null;
        _chatState = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final chatState = _chatState;
    if (chatState != null) {
      return ChatPage(
        state: chatState,
        colors: widget.colors,
        onOpenSettings: _openSettings,
        onSwitchHost: _openHosts,
      );
    }
    return ConnectPage(
      onReady: (gateway, host) => _replaceConnection(gateway, host: host),
      colors: widget.colors,
    );
  }

  @override
  void dispose() {
    _tapSub?.cancel();
    _deviceTools?.dispose();
    _notifyWatcher?.dispose();
    _chatState?.dispose();
    _gateway?.dispose();
    super.dispose();
  }
}
