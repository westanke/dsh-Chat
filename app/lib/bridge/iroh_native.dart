/// iroh 隧道在 Android 上的**进程内**启动通道。
///
/// 与 `iroh.dart` 的 `IrohLauncher` 分工：那边只管「拿到 http://127.0.0.1:port
/// 并探活」，这边只管「让原生层把隧道跑起来」。分开是为了让 Dart 侧的口径
/// （探活预算、回落、状态行）在两端完全一致。
///
/// 为什么不用子进程见 `android/app/src/main/kotlin/com/dsh/dshchat/IrohBridge.kt`：
/// iroh 的 netdev / DNS 解析在 Android 上需要 Application context（JNI），
/// 纯可执行文件拿不到，会在枚举网卡时 panic。
library;

import 'dart:io';

import 'package:flutter/services.dart';

import 'iroh.dart';

const MethodChannel _channel = MethodChannel('dsh/iroh');

/// 这个平台上是否走「原生进程内」路径（目前只有 Android）。
bool get irohInProcessSupported => Platform.isAndroid;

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
