/// 比扬云（BeyondNetwork）连接服务 —— 把「认证 → 建 TUN → 启加密会话」收口到一处。
///
/// 设计口径（为什么不放连接页里）：
/// - 比扬云 TUN 起来后，桥的 `100.64.x.x` 会自动成为 `EndpointKind.virtualNet`
///   候选地址，由现有 `selectEndpoint` 择优（见 endpoint_select.dart）。所以本服务
///   **不碰** `connectHost` 的核心逻辑——它只是在连接桥之前先把"虚拟网这条路"铺好。
/// - 会话状态机在 `beyond/beyond_session.dart`（纯 Dart，三端共用），平台 TUN 在
///   `dsh/beyondvpn` 原生通道；本文件只做编排、全局单例与凭证本地存储。
/// - 这是**可选能力**：平台不支持、账号没配、认证失败，一律回落原连接路径，
///   绝不能因为这条实验通道坏了就让 App 连不上桥（同 iroh 的纪律）。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../design/l10n.dart';
import 'beyond/beyond_api.dart';
import 'beyond/beyond_session.dart';
import 'beyond/beyond_tun.dart';

/// 比扬云当前状态（UI 直接订阅 [BeyondService] 的 ChangeNotifier 刷新）。
enum BeyondStatus {
  /// 未连接。
  idle,

  /// 正在登录并拉取组网配置。
  authenticating,

  /// 正在请求 TUN 权限 / 启动平台 TUN。
  startingTun,

  /// 正在 TCP 握手 + SMux 建流。
  connecting,

  /// TUN 与加密会话都就绪。
  connected,

  /// 失败（[BeyondState.error] 带原因）。
  failed,
}

/// 对外只读的状态快照。
@immutable
class BeyondState {
  const BeyondState({
    required this.status,
    this.detail = '',
    this.tunnelIp = '',
    this.error,
  });

  final BeyondStatus status;
  final String detail;
  final String tunnelIp;
  final String? error;

  bool get isBusy =>
      status == BeyondStatus.authenticating ||
      status == BeyondStatus.startingTun ||
      status == BeyondStatus.connecting;
}

/// 连接成功（TUN 与加密会话就绪且拿到虚拟网 IP）后，是否应自动返回连接页。
///
/// 用户 2026-12-21 口径：点「连接虚拟网」连上、拿到 IP 后自动跳回连接页，
/// 让用户直接在那儿选要连哪个服务器（虚拟网只是铺路，不是终点）。
/// 纯函数便于单测；失败/中间态一律返回 false——留在原页看错误或进度，不跳。
bool shouldReturnToConnectPage(BeyondState state) =>
    state.status == BeyondStatus.connected && state.tunnelIp.isNotEmpty;

/// 本地保存的比扬云账号（密码明文存本地偏好，仅供本机连接用，绝不上传/入日志）。
@immutable
class BeyondSavedCredentials {
  const BeyondSavedCredentials({
    required this.email,
    required this.password,
    this.baseUrl = 'https://api1.beyondnetwork.cn',
  });

  final String email;
  final String password;
  final String baseUrl;

  bool get isComplete => email.trim().isNotEmpty && password.isNotEmpty;

  /// 从本地偏好里的 JSON 恢复；坏数据退回空账号（不抛，连接页要能起来）。
  static BeyondSavedCredentials fromJsonString(String raw) {
    try {
      final m = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final e = m['email'];
      final p = m['password'];
      final b = m['baseUrl'];
      return BeyondSavedCredentials(
        email: e is String ? e : '',
        password: p is String ? p : '',
        baseUrl: b is String && b.isNotEmpty
            ? b
            : 'https://api1.beyondnetwork.cn',
      );
    } on Object {
      return const BeyondSavedCredentials(email: '', password: '');
    }
  }

  /// 序列化进本地偏好（只在本机，不上传/入日志）。
  String toJsonString() => jsonEncode({
    'email': email,
    'password': password,
    'baseUrl': baseUrl,
  });
}

/// 比扬云连接单例。
///
/// 必须位于 MaterialApp 之上或按需构造；本类不依赖 BuildContext。
class BeyondService extends ChangeNotifier {
  BeyondService._();

  static final BeyondService instance = BeyondService._();

  static const String _prefsKey = 'dsh.beyond.credentials';
  static const String _rememberKey = 'dsh.beyond.remember';

  final BeyondTunChannel _tun = BeyondTunChannel();
  BeyondSession? _session;
  BeyondSavedCredentials _saved = const BeyondSavedCredentials(
    email: '',
    password: '',
  );

  /// 是否记住账号密码（默认开，兼容旧存档：旧版本一直保存，缺键按开）。
  /// 关闭时立即清除本地已存凭据，重进页面不再回填。
  bool _remember = true;
  bool get remember => _remember;

  BeyondState _state = const BeyondState(status: BeyondStatus.idle);
  StreamSubscription<BeyondSessionEvent>? _eventSub;

  BeyondState get state => _state;
  BeyondSavedCredentials get saved => _saved;
  bool get connected => _state.status == BeyondStatus.connected;

  /// 平台是否支持建 TUN（不支持时 UI 应隐藏/禁用入口）。
  Future<bool> get platformSupported => _tun.prepare();

  /// 从本地恢复账号；失败保留默认（同 AppSettings 的容错纪律）。
  Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      // 记住开关：缺键按开（旧版本一直保存，兼容旧存档）。
      _remember = sp.getBool(_rememberKey) ?? true;
      final raw = sp.getString(_prefsKey);
      if (_remember && raw != null && raw.isNotEmpty) {
        _saved = BeyondSavedCredentials.fromJsonString(raw);
      } else if (!_remember) {
        _saved = const BeyondSavedCredentials(email: '', password: '');
      }
    } on Object {
      // 无插件/坏数据：保留默认，绝不让连接页起不来。
    }
    notifyListeners();
  }

  /// 切换「记住账号密码」。关闭时立即清除本地已存凭据并清空内存账号。
  Future<void> setRemember(bool value) async {
    if (_remember == value) return;
    _remember = value;
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_rememberKey, value);
      if (!value) {
        await sp.remove(_prefsKey);
        _saved = const BeyondSavedCredentials(email: '', password: '');
        notifyListeners();
      }
    } on Object {
      // 持久化失败不影响本次会话内的开关状态。
    }
  }

  /// 保存账号到本地（只在本机，不写入任何日志/上传）。
  /// 关闭「记住」时只更新内存账号供本次会话使用，不落盘。
  Future<void> saveCredentials(BeyondSavedCredentials c) async {
    _saved = c;
    notifyListeners();
    if (!_remember) return;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_prefsKey, c.toJsonString());
    } on Object {
      // 持久化失败不影响本次会话内使用。
    }
  }

  void _emit(BeyondState s) {
    _state = s;
    notifyListeners();
  }

  /// 连接比扬云：认证 → 建 TUN → 起加密会话。
  ///
  /// 任一步失败都 [disconnect] 清理现场并把状态置 failed，不留半截 TUN。
  Future<void> connect({
    BeyondSavedCredentials? credentials,
    void Function(String message)? onProgress,
  }) async {
    if (_state.isBusy) return;
    final c = credentials ?? _saved;
    if (!c.isComplete) {
      _emit(BeyondState(
        status: BeyondStatus.failed,
        error: L10n.tr('beyond.s1'),
      ));
      return;
    }
    await saveCredentials(c);
    try {
      _emit(BeyondState(
        status: BeyondStatus.authenticating,
        detail: L10n.tr('beyond.s2'),
      ));
      onProgress?.call(L10n.tr('beyond.s2'));
      final params = await beyondAuthenticate(
        BeyondCredentials(
          baseUrl: c.baseUrl,
          email: c.email.trim(),
          password: c.password,
        ),
      );

      _emit(BeyondState(
        status: BeyondStatus.startingTun,
        detail: L10n.tr('beyond.s3'),
      ));
      onProgress?.call(L10n.tr('beyond.s3'));
      // 平台不支持/授权被拒：prepare 返回 false，明确报错而不是假装成功。
      final prepared = await _tun.prepare();
      if (!prepared) {
        throw StateError(L10n.tr('beyond.s4'));
      }
      final started = await _tun.start(params.network);
      if (!started) {
        throw StateError(L10n.tr('beyond.s5'));
      }

      _emit(BeyondState(
        status: BeyondStatus.connecting,
        detail: L10n.tr('beyond.s6'),
        tunnelIp: params.network.ip,
      ));
      onProgress?.call(L10n.tr('beyond.s6'));
      final session = BeyondSession(_tun);
      _session = session;
      _eventSub = session.events.listen((event) {
        if (event is BeyondSessionDisconnected) {
          _emit(BeyondState(
            status: BeyondStatus.failed,
            tunnelIp: params.network.ip,
            detail: event.detail,
            error: event.error,
          ));
        }
      });
      await session.connect(params);

      _emit(BeyondState(
        status: BeyondStatus.connected,
        detail: L10n.tr('beyond.s7'),
        tunnelIp: params.network.ip,
      ));
      onProgress?.call(L10n.tr('beyond.s7'));
    } on Object catch (e) {
      await disconnect();
      _emit(BeyondState(
        status: BeyondStatus.failed,
        error: '$e',
      ));
    }
  }

  /// 断开并清理：停会话 → 关 TUN → 复位状态。
  Future<void> disconnect() async {
    final session = _session;
    _session = null;
    await _eventSub?.cancel();
    _eventSub = null;
    try {
      await session?.disconnect();
    } on Object {
      // 断开失败也要继续关 TUN。
    }
    try {
      await _tun.stop();
    } on Object {
      // 同上。
    }
    _emit(const BeyondState(status: BeyondStatus.idle));
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _session = null;
    _tun.dispose();
    super.dispose();
  }
}
