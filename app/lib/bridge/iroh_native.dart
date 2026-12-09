/// iroh 隧道在 **Android / 鸿蒙** 上的进程内启动通道。
///
/// 与 `iroh.dart` 的 `IrohLauncher` 分工：那边只管「拿到 http://127.0.0.1:port
/// 并探活」，这边只管「让原生层把隧道跑起来」。分开是为了让 Dart 侧的口径
/// （探活预算、回落、状态行）在两端完全一致。
///
/// 两条原生路径的取舍：
/// - **Android**：`MethodChannel` + JNI（`android/.../IrohBridge.kt`）。iroh 的
///   netdev / DNS 解析要从 JVM 拿 Application context，纯可执行文件拿不到，
///   会在枚举网卡时 panic。
/// - **鸿蒙（OpenHarmony）**：`dart:ffi` 直接调 `.so` 的 C ABI（见 `iroh_ffi.dart`）。
///   沙箱不允许 fork+exec 自带可执行文件，只能进程内加载；OHOS 的 netdev 走标准
///   socket / ifaddrs，不需要额外 context，所以省掉 ArkTS 中转这一层。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'iroh.dart';
import 'iroh_ffi.dart';

const MethodChannel _channel = MethodChannel('dsh/iroh');

/// 这个平台上是否走「原生进程内」路径（Android + 鸿蒙）。
bool get irohInProcessSupported =>
    Platform.isAndroid || defaultTargetPlatform == TargetPlatform.ohos;

/// 启动隧道；返回 0 表示已开始建连（是否真的通了由 [IrohLauncher] 探活决定）。
///
/// 非 Android 平台或原生层缺 lib 时返回 -1，调用方据此抛
/// [IrohLaunchException] 并回落地址表。
Future<int> startIrohInProcess({
  required String ticket,
  required IrohRelayMode relayMode,
  required String relayUrl,
  required int port,
}) async {
  if (!irohInProcessSupported) return -1;
  if (defaultTargetPlatform == TargetPlatform.ohos) {
    return startIrohInProcessOhos(
      ticket: ticket,
      relayMode: relayMode,
      relayUrl: relayUrl,
      port: port,
    );
  }
  try {
    final rc = await _channel.invokeMethod<int>('start', <String, Object>{
      'ticket': ticket,
      'relayMode': relayMode.name,
      'relayUrl': relayUrl,
      'port': port,
    });
    return rc ?? -1;
  } on PlatformException {
    return -1;
  } on MissingPluginException {
    return -1;
  }
}
