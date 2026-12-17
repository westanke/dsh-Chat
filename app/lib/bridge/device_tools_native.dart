/// 设备工具（device-tools）的**原生通道封装层**。
///
/// 原生侧契约（另一个团队实现，2026-12-03 定）：
/// - MethodChannel `dshchat/device_tools`
///   - `describe` → `{platform, modules: {name: {available, tools, permission}}}`
///   - `invoke({invocationId, tool, arguments, timeoutMs})` → 立即返回，结果走事件
///   - `cancel({invocationId})` → bool
///   - `requestPermission({module})` → bool
/// - EventChannel `dshchat/device_tools/events`
///   - `{type: 'result', invocationId, status: 'success'|'failure', result?, errorCode?, message?}`
///   - `{type: 'permission', module, permission}`
///
/// **没有原生通道的平台（鸿蒙 / iOS 未接入 / 桌面）不许崩**：
/// [MissingPluginException] 一律吞掉，`describe()` 回「无原生能力」。
/// 业务编排在 `device_tools_binder.dart`，本文件只做通道 ↔ Dart 对象映射。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'device_tools.dart';

/// 原生侧描述的一个模块。
class DeviceNativeModule {
  const DeviceNativeModule({
    required this.name,
    required this.available,
    this.tools = const <String>[],
    this.permission = 'unknown',
  });

  factory DeviceNativeModule.fromJson(String name, Map<String, dynamic> json) {
    return DeviceNativeModule(
      name: name,
      available: json['available'] == true,
      tools: _NativeFields.toolsOf(json['tools']),
      permission: _permissionOf(json['permission']),
    );
  }

  /// 模块 id（与 [DeviceToolModule.wire] 一致）。
  final String name;

  /// 本机是否具备该能力（iOS 无日历写入等场景为 false）。
  final bool available;

  /// 原生声明的工具名（空表 = 原生没给，不据此判「无工具」）。
  final List<String> tools;

  /// 权限状态，归一成小写下划线串：`granted` / `denied` / `not_determined`…
  final String permission;

  /// 原生权限是否已授予（`granted` / `authorized` / `allowed` 都认）。
  bool get granted =>
      permission == 'granted' ||
      permission == 'authorized' ||
      permission == 'allowed' ||
      permission == 'true';

  /// 权限是否被明确拒绝（不能靠一次 requestPermission 直接恢复）。
  bool get denied =>
      permission == 'denied' ||
      permission == 'restricted' ||
      permission == 'false';

  /// 尚未决定，可以弹系统授权框。
  bool get notDetermined =>
      permission == 'not_determined' ||
      permission == 'unknown' ||
      permission.isEmpty;

  /// 复制一份改权限状态（原生事件 `{type:'permission'}` 用它）。
  DeviceNativeModule withPermission(String next) => DeviceNativeModule(
    name: name,
    available: available,
    tools: tools,
    permission: _permissionOf(next),
  );

  static String _permissionOf(Object? raw) {
    if (raw is bool) return raw ? 'granted' : 'denied';
    if (raw == null) return 'unknown';
    final text = raw.toString().trim().toLowerCase();
    if (text.isEmpty) return 'unknown';
    // 原生可能回 `notDetermined` / `not-determined`：统一成下划线小写。
    return text.replaceAll('-', '_').replaceAll(' ', '_');
  }
}

/// `describe` 的完整应答。
class DeviceNativeDescription {
  const DeviceNativeDescription({
    required this.supported,
    this.platform,
    this.modules = const <String, DeviceNativeModule>{},
  });

  /// 当前平台没有该原生通道（鸿蒙 / 未接入的 iOS / 桌面）。
  const DeviceNativeDescription.unsupported()
    : supported = false,
      platform = null,
      modules = const <String, DeviceNativeModule>{};

  factory DeviceNativeDescription.fromJson(Object? raw) {
    if (raw is! Map) return const DeviceNativeDescription.unsupported();
    final platform = raw['platform'] is String
        ? raw['platform'] as String
        : null;
    final modulesRaw = raw['modules'];
    final modules = <String, DeviceNativeModule>{};
    if (modulesRaw is Map) {
      for (final entry in modulesRaw.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        final name = entry.key.toString();
        modules[name] = DeviceNativeModule.fromJson(
          name,
          Map<String, dynamic>.from(value),
        );
      }
    }
    return DeviceNativeDescription(
      supported: true,
      platform: platform == 'android' || platform == 'ios' ? platform : null,
      modules: modules,
    );
  }

  /// 是否有原生能力。
  final bool supported;

  /// `android` / `ios`；其它平台为 null（登记帧不声明 platform）。
  final String? platform;

  /// 模块名 → 模块描述（缺项 = 该模块原生不支持）。
  final Map<String, DeviceNativeModule> modules;

  /// 取模块描述；缺项回「不支持」而不是 null，UI 不用到处判空。
  DeviceNativeModule module(String name) =>
      modules[name] ??
      DeviceNativeModule(name: name, available: false, permission: 'unknown');
}

/// 原生侧推送的事件。
sealed class DeviceNativeEvent {
  const DeviceNativeEvent();

  /// 线上事件 → Dart 对象；坏帧回 [DeviceNativeUnknownEvent]，绝不抛。
  static DeviceNativeEvent fromWire(Object? raw) {
    final map = raw is Map
        ? Map<String, dynamic>.from(raw)
        : const <String, dynamic>{};
    final type = map['type'] is String ? map['type'] as String : '';
    switch (type) {
      case 'result':
        final status = map['status'];
        final errorMap = map['error'] is Map
            ? Map<String, dynamic>.from(map['error'] as Map)
            : const <String, dynamic>{};
        final errorCode = map['errorCode'] is String
            ? map['errorCode'] as String
            : (errorMap['code'] is String ? errorMap['code'] as String : null);
        final rawSuccess = map['success'];
        final success =
            (status == 'success') ||
            (status == null && rawSuccess is bool && rawSuccess) ||
            (status == null && rawSuccess == null && errorCode == null);
        return DeviceNativeResultEvent(
          invocationId: map['invocationId'] is String
              ? map['invocationId'] as String
              : '',
          success: success,
          result: map['result'] is Map
              ? Map<String, dynamic>.from(map['result'] as Map)
              : null,
          errorCode: errorCode,
          message: map['message'] is String
              ? map['message'] as String
              : (errorMap['message'] is String
                    ? errorMap['message'] as String
                    : ''),
        );
      case 'permission':
        return DeviceNativePermissionEvent(
          module: map['module'] is String ? map['module'] as String : '',
          permission: map['permission'] is bool
              ? (map['permission'] as bool ? 'granted' : 'denied')
              : (map['permission'] is String
                    ? map['permission'] as String
                    : 'unknown'),
        );
      default:
        return DeviceNativeUnknownEvent(map);
    }
  }
}

/// 一次原生调用的异步结果。
final class DeviceNativeResultEvent extends DeviceNativeEvent {
  const DeviceNativeResultEvent({
    required this.invocationId,
    required this.success,
    this.result,
    this.errorCode,
    this.message = '',
  });

  final String invocationId;
  final bool success;
  final Map<String, dynamic>? result;
  final String? errorCode;
  final String message;

  /// 转成协议层结果（[tool] 只供本地重试策略，不进线上帧）。
  DeviceToolOutcome toOutcome({String? tool}) {
    if (success) {
      return DeviceToolOutcome.success(result ?? const {}, tool: tool);
    }
    return DeviceToolOutcome.failure(
      DeviceToolError(
        code: (errorCode == null || errorCode!.isEmpty)
            ? 'device_error'
            : errorCode!,
        message: message,
      ),
      tool: tool,
    );
  }
}

/// 原生侧权限变化（系统设置里改了权限，或用户刚授权）。
final class DeviceNativePermissionEvent extends DeviceNativeEvent {
  const DeviceNativePermissionEvent({
    required this.module,
    required this.permission,
  });

  final String module;
  final String permission;
}

/// 不认识的事件：保留原始载荷，调用方忽略即可。
final class DeviceNativeUnknownEvent extends DeviceNativeEvent {
  const DeviceNativeUnknownEvent(this.raw);

  final Map<String, dynamic> raw;
}

/// 原生通道抽象：测试注入假实现，生产走 [DeviceToolsNative]。
abstract class DeviceToolsNativeChannel {
  Future<DeviceNativeDescription> describe();

  /// 发起调用（原生契约：立即返回，结果从 [events] 回来）。
  Future<void> invoke({
    required String invocationId,
    required String tool,
    required Map<String, dynamic> arguments,
    required int timeoutMs,
  });

  Future<bool> cancel(String invocationId);

  Future<bool> requestPermission(String module);

  Stream<DeviceNativeEvent> get events;
}

/// 真机实现：两条通道 + 缺通道降级。
class DeviceToolsNative implements DeviceToolsNativeChannel {
  DeviceToolsNative({MethodChannel? methodChannel, EventChannel? eventChannel})
    : _methods = methodChannel ?? const MethodChannel('dshchat/device_tools'),
      _eventChannel =
          eventChannel ?? const EventChannel('dshchat/device_tools/events');

  final MethodChannel _methods;
  final EventChannel _eventChannel;

  Stream<DeviceNativeEvent>? _events;

  /// 原生 device-tools 通道目前只在 Android / iOS 实现
  /// （见 `app/android/.../DeviceToolsChannel.kt`；鸿蒙 / 桌面 / Web 未接入）。
  /// 这些平台上直接降级，不发起注定落空的 MethodChannel 调用——否则 ohos 每次
  /// 连接都会刷 `No registered handler for dshchat/device_tools`（真机实证）。
  /// 与 speech.dart 的 NativeSpeechRecorder.platformSupported 同一口径。
  static bool get platformSupported =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Future<DeviceNativeDescription> describe() async {
    if (!platformSupported) {
      return const DeviceNativeDescription.unsupported();
    }
    try {
      final raw = await _methods.invokeMethod<Object?>('describe');
      final parsed = DeviceNativeDescription.fromJson(raw);
      // describe 回空对象也算「通道在但没登记任何模块」：仍按有原生能力处理，
      // 只是模块全不可用（面板据此显示「不支持」）。
      return parsed;
    } on MissingPluginException {
      return const DeviceNativeDescription.unsupported();
    } on PlatformException catch (e) {
      debugPrint('[device-tools] describe platform error: ${e.code}');
      return const DeviceNativeDescription.unsupported();
    }
  }

  @override
  Future<void> invoke({
    required String invocationId,
    required String tool,
    required Map<String, dynamic> arguments,
    required int timeoutMs,
  }) async {
    if (!platformSupported) return;
    try {
      await _methods.invokeMethod<void>('invoke', <String, dynamic>{
        'invocationId': invocationId,
        'tool': tool,
        'arguments': arguments,
        'timeoutMs': timeoutMs,
      });
    } on MissingPluginException {
      // 没通道时按「无原生能力」处理；调用方不会走到这里（未登记不派发）。
      return;
    }
  }

  @override
  Future<bool> cancel(String invocationId) async {
    if (!platformSupported) return false;
    try {
      final ok = await _methods.invokeMethod<bool>('cancel', <String, dynamic>{
        'invocationId': invocationId,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      debugPrint('[device-tools] cancel platform error: ${e.code}');
      return false;
    }
  }

  @override
  Future<bool> requestPermission(String module) async {
    if (!platformSupported) return false;
    try {
      final ok = await _methods.invokeMethod<bool>(
        'requestPermission',
        <String, dynamic>{'module': module},
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      debugPrint('[device-tools] requestPermission error: ${e.code}');
      return false;
    }
  }

  @override
  Stream<DeviceNativeEvent> get events => platformSupported
      ? (_events ??= _openEvents())
      : const Stream<DeviceNativeEvent>.empty();

  Stream<DeviceNativeEvent> _openEvents() {
    return _eventChannel
        .receiveBroadcastStream()
        .map(DeviceNativeEvent.fromWire)
        // 没通道的平台会在订阅时报 MissingPluginException；吞掉即可，面板照常
        // 显示「不支持」。其它平台错误同样只记录，不让流把上层打崩。
        .handleError((Object error, StackTrace stack) {
          if (error is MissingPluginException) return;
          debugPrint('[device-tools] native event error: $error');
        });
  }
}

/// 工具函数集合（放类外，避免污染公开 API 命名空间）。
class _NativeFields {
  const _NativeFields._();

  static List<String> toolsOf(Object? raw) {
    if (raw is! List) return const <String>[];
    return <String>[
      for (final e in raw)
        if (e is String) e,
    ];
  }
}
