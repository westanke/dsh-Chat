/// iroh 隧道在**鸿蒙 / iOS**上的进程内启动通道（`dart:ffi`，不经 ArkTS / Swift 中转）。
///
/// 为什么鸿蒙和 Android 的接法不同：
/// - Android 走 `MethodChannel` + JNI，是因为 iroh 的 netdev / DNS 要从 JVM 拿
///   Application context（拿不到就在枚举网卡时 panic）；
/// - 鸿蒙应用沙箱**不允许 fork+exec 自带可执行文件**，能进进程的只有 `.so`；
///   iOS 同样不允许 fork+exec，且不允许自带动态库，只能把 `.a` 静态链接进 Runner.app。
///   两者的 netdev 都走标准 socket / ifaddrs，不需要额外 context，所以共用一条纯 C ABI
///   （`iroh_serve_start`），鸿蒙用 `DynamicLibrary.open`，iOS 用 `DynamicLibrary.process`。
///
/// 原生库分别由 `scripts/build-iroh-ohos.sh`（`aarch64-unknown-linux-ohos` → `.so`）
/// 与 `scripts/build-iroh-ios.sh`（`aarch64-apple-ios` → `.a`，静态链接进 Runner）构建，
/// 产物均**不入库**。
library;

import 'dart:ffi';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;

import 'package:ffi/ffi.dart';

import 'iroh.dart';

/// `iroh_serve_start` 的签名：0 = 已开始建连，负数 = 失败。
typedef _StartNative =
    Int32 Function(
      Pointer<Utf8> ticket,
      Pointer<Utf8> relayMode,
      Pointer<Utf8> relayUrl,
      Uint16 port,
    );
typedef _StartDart =
    int Function(
      Pointer<Utf8> ticket,
      Pointer<Utf8> relayMode,
      Pointer<Utf8> relayUrl,
      int port,
    );

typedef _AbiNative = Uint32 Function();
typedef _AbiDart = int Function();

/// 鸿蒙打包进 HAP 后的真实位置（`entry/libs/arm64-v8a/` 会被装到 bundle 的 libs/arm64）。
const List<String> _candidateNames = <String>[
  'libiroh_bridge.so',
  '/data/storage/el1/bundle/libs/arm64/libiroh_bridge.so',
];

DynamicLibrary? _lib;
bool _tried = false;

/// 打开原生库；找不到返回 null（调用方据此回落到地址表，不抛异常）。
DynamicLibrary? _library() {
  if (_tried) return _lib;
  _tried = true;
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    // iOS 静态链接进 Runner.app，符号在主进程里，没有可 DynamicLibrary.open 的 .so/.dylib。
    try {
      _lib = DynamicLibrary.process();
      return _lib;
    } on ArgumentError {
      return null;
    }
  }
  for (final name in _candidateNames) {
    try {
      _lib = DynamicLibrary.open(name);
      return _lib;
    } on ArgumentError {
      continue;
    }
  }
  return null;
}

/// 当前平台的 iroh 原生库是否可用（库/符号缺失 = 不可用，不报错）。
bool get irohOhosLibAvailable => _library() != null;

/// 原生库的 ABI 版本（1 = 当前接口）；库或符号不存在返回 0。
int get irohOhosAbiVersion {
  final lib = _library();
  if (lib == null) return 0;
  try {
    return lib.lookupFunction<_AbiNative, _AbiDart>('iroh_serve_abi_version')();
  } on ArgumentError {
    return 0;
  }
}

/// 启动隧道；返回 0 表示已开始建连（是否真的通了由 [IrohLauncher] 探活决定）。
///
/// 与 Android 那条路的契约完全一致：非 0 一律视为失败，调用方抛
/// [IrohLaunchException] 并回落地址表。
int startIrohInProcessFfi({
  required String ticket,
  required IrohRelayMode relayMode,
  required String relayUrl,
  required int port,
}) {
  final lib = _library();
  if (lib == null) return -1;
  final _StartDart start;
  try {
    start = lib.lookupFunction<_StartNative, _StartDart>('iroh_serve_start');
  } on ArgumentError {
    return -1;
  }
  final ticketPtr = ticket.toNativeUtf8();
  final modePtr = relayMode.name.toNativeUtf8();
  final urlPtr = relayUrl.toNativeUtf8();
  try {
    return start(ticketPtr, modePtr, urlPtr, port);
  } finally {
    malloc.free(ticketPtr);
    malloc.free(modePtr);
    malloc.free(urlPtr);
  }
}
