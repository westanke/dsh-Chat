/// 比扬云 TUN 通道：Flutter 侧对原生 VPN 接口的薄封装。
///
/// 业务状态机不在这里，全在 [BeyondSession]；本类只做 MethodChannel 转发与
/// EventChannel 收包。平台不支持时 [prepare] 返回 false 且不抛异常，由上层
/// 转成 UI 文案（Android/iOS/鸿蒙三个插件实现由主 agent 负责）。
library;

import 'dart:async';

import 'package:flutter/services.dart';

import '../dlog.dart';
import 'beyond_api.dart';

class BeyondTunChannel {
  BeyondTunChannel({MethodChannel? method, EventChannel? events})
      : _method = method ?? const MethodChannel(methodChannel),
        _events = events ?? const EventChannel(eventChannel);

  static const String methodChannel = 'dsh/beyondvpn';
  static const String eventChannel = 'dsh/beyondvpn/packets';

  final MethodChannel _method;
  final EventChannel _events;
  final StreamController<Uint8List> _packets =
      StreamController<Uint8List>.broadcast();
  StreamSubscription<Object?>? _subscription;

  /// TUN 读到的 IP 包。
  Stream<Uint8List> get packets => _packets.stream;

  /// 请求 VPN 权限/准备；平台没有实现或用户拒绝都返回 false，不抛。
  Future<bool> prepare() async {
    try {
      return await _method.invokeMethod<bool>('prepare') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 启动 TUN；[net] 来自 acquire 响应。
  Future<bool> start(BeyondNetwork net) async {
    try {
      _subscribe();
      final ok = await _method.invokeMethod<bool>('start', net.toJson()) ?? false;
      if (!ok) {
        DshLog.w('beyond TUN start 返回 false（原生 establish 失败/超时/未授权）');
      }
      return ok;
    } on MissingPluginException {
      DshLog.w('beyond TUN start: 平台未实现通道');
      return false;
    } on PlatformException catch (e) {
      // 以前直接吞掉，日志里只剩「启动失败」却看不到原生 bad_args 的原因。
      DshLog.w('beyond TUN start 平台错误: ${e.code} ${e.message}');
      return false;
    }
  }

  /// 停止 TUN。
  Future<bool> stop() async {
    try {
      return await _method.invokeMethod<bool>('stop') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 查询原生侧状态；拿不到时返回空 map，不抛。
  Future<Map<String, dynamic>> status() async {
    try {
      final result = await _method.invokeMethod('status');
      if (result is Map) {
        return {
          for (final entry in result.entries)
            entry.key.toString(): entry.value,
        };
      }
    } on MissingPluginException {
      return <String, dynamic>{};
    } on PlatformException {
      return <String, dynamic>{};
    }
    return <String, dynamic>{};
  }

  /// 把一个解密后的 IP 包写回 TUN。
  Future<bool> write(Uint8List packet) async {
    try {
      return await _method.invokeMethod<bool>('write', packet) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  void _subscribe() {
    if (_subscription != null) return;
    _subscription = _events.receiveBroadcastStream().listen(
      (Object? event) {
        if (_packets.isClosed) return;
        if (event is Uint8List) {
          _packets.add(event);
        } else if (event is List<int>) {
          _packets.add(Uint8List.fromList(event));
        }
      },
      onError: (Object _) {
        // 原生通道偶发错误不应终止整条收包流。
      },
    );
  }

  void dispose() {
    _subscription?.cancel();
    _subscription = null;
    _packets.close();
  }
}
