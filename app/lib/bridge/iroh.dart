/// iroh 隧道（实验性第二 provider）的**客户端侧**：把桥的 iroh ticket 变成
/// `http://127.0.0.1:<port>`，现有 `GatewayClient` 零改动复用。
///
/// ## 为什么是本地 sidecar，不是 Dart 里的 iroh
///
/// iroh 是 QUIC 端到端连接，Dart 侧没有 UDP/QUIC 栈。把「连 iroh + 本地 TCP 监听」
/// 交给一个随 APK 打包的原生可执行文件（`libiroh_bridge.so`，Rust 编译的 aarch64 二进制，
/// 放在 `jniLibs/arm64-v8a/` 由系统解压到 `nativeLibraryDir`），Dart 只需要
/// `Process.start` 它、等本地端口起来，然后照常连 `127.0.0.1`。
///
/// 这条路不新增任何传输抽象：WS 与 REST 都还是 HTTP over TCP，只是终点从
/// 「桥的公网/LAN 地址」换成了「本机回环上的 sidecar」。
///
/// ## 保留旧路径
///
/// iroh 是**可选**开关（设置里默认关）。关着、没有 ticket、平台不支持、或 sidecar
/// 起不来，一律回到原来的候选地址表 —— 不允许因为这条实验通道坏了而连不上桥。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../design/l10n.dart';

/// 原生进程内启动的注入点（类型见 [IrohLauncher] 的 startInProcess）。
///
/// 返回 0 表示已开始建连；非 0 视为启动失败、调用方回落地址表。
typedef IrohInProcessStarter = Future<int> Function({
  required String ticket,
  required IrohRelayMode relayMode,
  required String relayUrl,
  required int port,
});

/// 中继模式（与桥侧设置同名，wire 上是小写字符串）。
enum IrohRelayMode {
  /// 公共中继（默认）：n0 的托管节点，海外为主。
  ap,

  /// 自建中继（必填 https 地址）。
  custom,

  /// 关闭中继：只在能直连的网络里用（同局域网/双公网 IPv6）。
  off;

  static IrohRelayMode fromName(Object? name) =>
      values.asNameMap()[name is String ? name : ''] ?? IrohRelayMode.ap;
}

/// 客户端能不能跑 iroh 隧道。
///
/// 桌面端跑随包的 sidecar 可执行文件；Android 走 JNI、鸿蒙与 iOS 走 FFI（都在进程内）。
/// iOS 的 `.a` 静态链接进 Runner.app，`DynamicLibrary.process()` 取符号；
/// 若静态库未编入，则 `startIrohInProcessFfi` 返回 -1，自动回落地址表。
bool irohPlatformSupported([TargetPlatform? platform]) {
  final p = platform ?? defaultTargetPlatform;
  return p == TargetPlatform.android ||
      p == TargetPlatform.ohos ||
      p == TargetPlatform.iOS ||
      p == TargetPlatform.linux ||
      p == TargetPlatform.macOS ||
      p == TargetPlatform.windows;
}

/// sidecar 的参数（纯函数，单测直接钉参数形状）。
///
/// `--listen 127.0.0.1:0` 由系统挑端口的话，sidecar 打印的是请求值而不是实际值，
/// 拿不到真实端口 —— 所以端口由 Dart 先选好再传。
List<String> irohDialArgs({
  required String ticket,
  required int port,
  IrohRelayMode relayMode = IrohRelayMode.ap,
  String relayUrl = '',
}) {
  final args = <String>[
    'dial',
    '--ticket',
    ticket,
    '--listen',
    '127.0.0.1:$port',
    '--relay-mode',
    relayMode.name,
  ];
  if (relayMode == IrohRelayMode.custom && relayUrl.trim().isNotEmpty) {
    args.addAll(['--relay-url', relayUrl.trim()]);
  }
  return args;
}

/// 自建中继地址是否可用（与桥侧同一条判据：必须 https 且有主机名）。
bool validIrohRelayUrl(String url) {
  final u = Uri.tryParse(url.trim());
  return u != null &&
      u.scheme == 'https' &&
      u.host.isNotEmpty &&
      !u.host.contains(' ');
}

/// 一条已就绪的本地隧道。
class IrohTunnel {
  IrohTunnel._(this._process, this.port, this.ticket);

  final Process? _process;
  final int port;
  final String ticket;

  bool get running => !_stopped && (_process?.pid ?? 1) > 0;
  bool _stopped = false;

  /// 现有 `GatewayClient` 可以直接吃的地址。
  String get baseUrl => 'http://127.0.0.1:$port';

  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    final process = _process;
    // 进程内隧道（Android JNI）没有子进程可杀：它随 App 进程一起结束，
    // 换 host 重连时复用同一个本地端口即可。
    if (process == null) return;
    try {
      process.kill(ProcessSignal.sigterm);
    } on Object {
      // 进程可能已经自己退出（桥重启/杀后台），忽略。
    }
    // 给 1s 收尾，再强杀 —— 残留进程会占着端口，下次启动就撞。
    try {
      await process.exitCode.timeout(const Duration(seconds: 1));
    } on TimeoutException {
      try {
        process.kill(ProcessSignal.sigkill);
      } on Object {
        // 同上。
      }
    }
  }
}

/// 拉起 sidecar 并等本地端口真的能打通桥。
///
/// 就绪判据用的是**桥自己的** `/api/v1/healthz`（隧道专用端口上免鉴权）：
/// 端口能连上但 iroh 还没建连时它也返回不了 200，所以这是「端到端通了」而不是
/// 「进程起来了」。
class IrohLauncher {
  IrohLauncher({
    this.binaryPath,
    this.probeTimeout = const Duration(seconds: 45),
    Future<Process> Function(String, List<String>)? spawn,
    Future<bool> Function(String url, Duration timeout)? probe,
    this._startInProcess,
  }) : _spawn = spawn ?? _defaultSpawn,
       _probe = probe ?? _defaultProbe;

  /// 可执行文件路径；null 表示用平台默认（Android 走 nativeLibraryDir）。
  final String? binaryPath;
  final Duration probeTimeout;
  final Future<Process> Function(String, List<String>) _spawn;
  final Future<bool> Function(String url, Duration timeout) _probe;

  /// Android 走原生进程内启动（子进程拿不到 Android context，见 IrohBridge.kt）。
  /// 为 null 时退回 Process.start（桌面/脚本场景）。
  final IrohInProcessStarter? _startInProcess;

  static Future<Process> _defaultSpawn(String bin, List<String> args) =>
      Process.start(bin, args, mode: ProcessStartMode.normal);

  static Future<bool> _defaultProbe(String url, Duration timeout) async {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..findProxy = ((_) => 'DIRECT');
    try {
      final req = await client.getUrl(Uri.parse(url)).timeout(timeout);
      final res = await req.close().timeout(timeout);
      await res.drain<void>().timeout(timeout);
      return res.statusCode == 200;
    } on Object {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// 起隧道。失败抛 [IrohLaunchException]（调用方据此回落旧路径）。
  Future<IrohTunnel> start({
    required String ticket,
    required String binPath,
    IrohRelayMode relayMode = IrohRelayMode.ap,
    String relayUrl = '',
  }) async {
    if (ticket.trim().isEmpty) {
      throw IrohLaunchException(L10n.tr('bridge-net.s130'));
    }
    if (relayMode == IrohRelayMode.custom && !validIrohRelayUrl(relayUrl)) {
      throw IrohLaunchException(L10n.tr('bridge-net.s131'));
    }
    final port = await _freePort();
    final inProcess = _startInProcess;
    if (inProcess != null) {
      // 原生进程内启动：不拉子进程，探活口径与子进程路径完全一致。
      final rc = await inProcess(
        ticket: ticket.trim(),
        relayMode: relayMode,
        relayUrl: relayUrl,
        port: port,
      );
      if (rc != 0) {
        throw IrohLaunchException(L10n.tr('bridge-net.s132', {'rc': rc}));
      }
      final tunnel = IrohTunnel._(null, port, ticket.trim());
      await _waitUntilReachable(port, () => tunnel.running);
      return tunnel;
    }
    final List<String> args = irohDialArgs(
      ticket: ticket.trim(),
      port: port,
      relayMode: relayMode,
      relayUrl: relayUrl,
    );
    final Process process;
    try {
      process = await _spawn(binPath, args);
    } on ProcessException catch (e) {
      throw IrohLaunchException(
        L10n.tr('bridge-net.s133', {'error': e.message}),
      );
    }
    // 不读走 stdout/stderr 会让管道缓冲塞满后 sidecar 卡死。
    process.stdout.listen((_) {}, onError: (_) {});
    process.stderr.listen((_) {}, onError: (_) {});
    // 真机联调用的落盘日志（debug 才写）：sidecar 崩了才有据可查。
    if (kDebugMode) {
      try {
        final log = File('${Directory.systemTemp.path}/iroh-sidecar.log');
        log.writeAsStringSync(
          '--- spawn ${DateTime.now().toIso8601String()} $binPath $args\n',
        );
        process.stdout.listen(
          (l) => log.writeAsStringSync(
            String.fromCharCodes(l),
            mode: FileMode.append,
          ),
          onError: (_) {},
        );
        process.stderr.listen(
          (l) => log.writeAsStringSync(
            String.fromCharCodes(l),
            mode: FileMode.append,
          ),
          onError: (_) {},
        );
      } catch (_) {}
    }

    var alive = true;
    unawaited(process.exitCode.then((_) => alive = false));
    try {
      await _waitUntilReachable(port, () => alive);
    } on IrohLaunchException {
      try {
        process.kill(ProcessSignal.sigkill);
      } on Object {
        // 已经退了。
      }
      rethrow;
    }
    return IrohTunnel._(process, port, ticket.trim());
  }

  /// 等本地端口真的通到桥（探 `/api/v1/healthz`）。
  ///
  /// 冷启动的第一条请求要等 iroh 建连（公网 relay 1.3–2.5s，首字节实测 1.5–5.4s），
  /// 单次探活给 12s，整体再用 [probeTimeout] 兜。
  Future<void> _waitUntilReachable(int port, bool Function() isAlive) async {
    final deadline = DateTime.now().add(probeTimeout);
    while (DateTime.now().isBefore(deadline)) {
      if (!isAlive()) {
        throw IrohLaunchException(L10n.tr('bridge-net.s134'));
      }
      if (await _probe(
        'http://127.0.0.1:$port/api/v1/healthz',
        const Duration(seconds: 12),
      )) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    throw IrohLaunchException(L10n.tr('bridge-net.s135'));
  }

  /// 让系统挑一个空闲端口（bind 0 再立刻释放），交给 sidecar 用。
  ///
  /// 释放与 sidecar 绑定之间有个毫秒级窗口，被占用的概率极低；而且真撞上了
  /// sidecar 会绑定失败、就绪探测超时，调用方回落到旧路径 —— 不会连错地方。
  Future<int> _freePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }
}

class IrohLaunchException implements Exception {
  const IrohLaunchException(this.message);
  final String message;
  @override
  String toString() => message;
}
