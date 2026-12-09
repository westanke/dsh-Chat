/// iroh 隧道在**鸿蒙**上的进程内启动通道（`dart:ffi`，不经 ArkTS 中转）。
///
/// 为什么鸿蒙和 Android 的接法不同：
/// - Android 走 `MethodChannel` + JNI，是因为 iroh 的 netdev / DNS 要从 JVM 拿
///   Application context（拿不到就在枚举网卡时 panic）；
/// - 鸿蒙应用沙箱**不允许 fork+exec 自带可执行文件**，能进进程的只有 `.so`；
///   而 OHOS 上的 netdev 走标准 socket / ifaddrs，不需要额外 context，
///   所以一条纯 C ABI 就够，`DynamicLibrary.open` 之后直接调，省掉 ArkTS 一层转发。
///
/// 原生库由 `scripts/build-iroh-ohos.sh` 交叉编译（`aarch64-unknown-linux-ohos`），
/// 产物放 `app/ohos/entry/libs/arm64-v8a/libiroh_bridge.so`（**不入库**）。
library;

import 'dart:ffi';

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

/// 打包进 HAP 后的真实位置（`entry/libs/arm64-v8a/` 会被装到 bundle 的 libs/arm64）。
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

/// 这个平台的 iroh 原生库是否可用（库缺失 = 不可用，不报错）。
bool get irohOhosLibAvailable => _library() != null;

/// 原生库的 ABI 版本（1 = 当前接口）；库不存在返回 0。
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
int startIrohInProcessOhos({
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
