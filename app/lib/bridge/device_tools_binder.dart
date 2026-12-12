/// 设备工具编排层：网关 ↔ `DeviceToolsController` ↔ 原生通道。连接 `ready` 后
/// `describe()` → `register()`（revision 单调递增），随后把 invoke 派发给原生；
/// 断线不清状态，重连重登记；写入类与 `outcome_unknown` 失败不重试。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'device_tools.dart';
import 'device_tools_controller.dart';
import 'device_tools_native.dart';
import 'dlog.dart';
import 'gateway.dart';
import '../design/l10n.dart';

/// 把三条链路串起来。一个 [GatewayClient] 一个实例，App 启动时 `start()`。
class DeviceToolsBinder extends ChangeNotifier {
  DeviceToolsBinder({
    required this.gateway,
    required this.controller,
    DeviceToolsNativeChannel? native,
  }) : native = native ?? DeviceToolsNative();

  final GatewayClient gateway;
  final DeviceToolsController controller;
  final DeviceToolsNativeChannel native;

  StreamSubscription<GatewayState>? _stateSub;
  StreamSubscription<Map<String, dynamic>>? _rawSub;
  StreamSubscription<DeviceToolInvocation>? _invokeSub;
  StreamSubscription<DeviceToolCancel>? _cancelSub;
  StreamSubscription<DeviceNativeEvent>? _eventSub;

  DeviceNativeDescription? _description;
  final Map<String, bool> _enabledPrefs = <String, bool>{};
  final Map<String, _PendingCall> _pending = <String, _PendingCall>{};
  final Set<String> _cancelledEarly = <String>{};

  bool _started = false;
  bool _disposed = false;
  bool _connectInFlight = false;
  bool _connectQueued = false;
  int _generation = 0;
  int _revision = 0;

  bool get hasNativeChannel => _description?.supported ?? false;
  DeviceNativeDescription? get description => _description;
  bool get isConnected => gateway.currentState == GatewayState.ready;

  bool isModuleEnabled(DeviceToolModule module) {
    final mod = _description?.module(module.wire);
    if (mod == null || !mod.available) return false;
    return _enabledPrefs[module.wire] ?? mod.granted;
  }

  /// 订阅所有流；可重复调用，只有第一次生效。
  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    _stateSub = gateway.state.listen(_onState);
    _rawSub = gateway.rawFrames.listen(_onRawFrame);
    _invokeSub = controller.invocations.listen((inv) {
      unawaited(_onInvocation(inv));
    });
    _cancelSub = controller.cancels.listen(_onCancel);
    try {
      _eventSub = native.events.listen(
        _onNativeEvent,
        onError: (Object error, StackTrace _) {
          DshLog.w('[device-tools] native events error: $error');
        },
      );
    } catch (error) {
      DshLog.w('[device-tools] native events unavailable: $error');
    }
    await ensureDescription();
    if (!_disposed && gateway.currentState == GatewayState.ready) {
      unawaited(_connect());
    }
  }

  Future<DeviceNativeDescription> ensureDescription() async =>
      _description ?? await _describeSafe();

  Future<DeviceNativeDescription> refreshDescription() => _describeSafe();

  // --- 连接 / 登记 ------------------------------------------------------------

  void _onState(GatewayState state) {
    if (_disposed) return;
    if (state == GatewayState.ready) unawaited(_connect());
    _notify();
  }

  Future<void> _connect() async {
    if (_disposed) return;
    if (_connectInFlight) {
      _connectQueued = true;
      return;
    }
    _connectInFlight = true;
    try {
      do {
        _connectQueued = false;
        await _connectOnce(++_generation);
      } while (_connectQueued && !_disposed);
    } finally {
      _connectInFlight = false;
    }
  }

  Future<void> _connectOnce(int generation) async {
    final desc = await _describeSafe();
    if (_disposed || generation != _generation) return;
    if (!desc.supported) {
      DshLog.w('[device-tools] no native channel, skip registration');
      return;
    }
    if (!controller.isSupported) return;
    await _register(generation);
  }

  Future<DeviceNativeDescription> _describeSafe() async {
    DeviceNativeDescription desc;
    try {
      desc = await native.describe();
    } catch (error) {
      DshLog.w('[device-tools] describe failed: $error');
      desc = const DeviceNativeDescription.unsupported();
    }
    if (!_disposed) _description = desc;
    _notify();
    return desc;
  }

  Future<void> _register(
    int generation, {
    Map<String, bool>? permissionChanges,
  }) async {
    final desc = _description;
    if (desc == null || !desc.supported) return;
    if (_disposed || generation != _generation) return;
    try {
      await controller.register(
        capabilityRevision: _nextRevision(),
        modules: _moduleStates(desc),
        platform: desc.platform,
        permissionChanges: permissionChanges,
      );
    } catch (error) {
      DshLog.w('[device-tools] register failed: $error');
    }
    _notify();
  }

  List<DeviceToolModuleState> _moduleStates(DeviceNativeDescription desc) {
    return <DeviceToolModuleState>[
      for (final module in DeviceToolModule.values)
        if (desc.module(module.wire) case final mod)
          DeviceToolModuleState(
            id: module.wire,
            enabled: isModuleEnabled(module),
            available: mod.available,
            tools: mod.tools.isEmpty ? null : mod.tools,
          ),
    ];
  }

  int _nextRevision() {
    final hello = _helloRevision();
    final base = hello > 0 ? hello : DateTime.now().millisecondsSinceEpoch;
    _revision = _revision < base ? base : _revision + 1;
    return _revision;
  }

  int _helloRevision() {
    const prefix = 'device-tools-v';
    for (final capability in gateway.capabilities) {
      if (!capability.startsWith(prefix)) continue;
      final value = int.tryParse(capability.substring(prefix.length));
      if (value != null && value >= 1) return value;
    }
    return 0;
  }

  // --- 服务端推送帧 -----------------------------------------------------------

  void _onRawFrame(Map<String, dynamic> frame) {
    if (_disposed) return;
    final kind = frame['kind'];
    final raw = frame['data'];
    final data = raw is Map
        ? Map<String, dynamic>.from(raw)
        : const <String, dynamic>{};
    switch (kind) {
      case 'device-tool-invoke':
        DshLog.w(
          '[device-tools] invoke tool=${data['tool']} id=${data['invocationId']}',
        );
        controller.ingestInvoke(data);
      case 'device-tool-cancel':
        controller.ingestCancel(data);
      case 'device-tools-permissions':
        controller.ingestPermissions(data);
    }
  }

  // --- 执行 -------------------------------------------------------------------

  Future<void> _onInvocation(DeviceToolInvocation invocation) async {
    if (_disposed) return;
    DshLog.w(
      '[device-tools] run ${invocation.tool} id=${invocation.invocationId}',
    );
    final id = invocation.invocationId;
    if (_cancelledEarly.remove(id)) {
      await _sendCancelled(id);
      return;
    }
    final pending = _PendingCall(invocation);
    _pending[id] = pending;
    try {
      final desc = await ensureDescription();
      if (_disposed || pending.cancelled) return;
      if (!desc.supported) {
        await _sendOutcome(
          invocation,
          DeviceToolOutcome.failure(
            DeviceToolError(
              code: 'unsupported',
              message: L10n.tr('bridge-net.s97'),
            ),
            tool: invocation.tool,
          ),
        );
        return;
      }
      if (!controller.isRegistered) return;

      var outcome = await _attempt(pending);
      if (_disposed || outcome == null || pending.cancelled) return;
      if (_shouldAutoRetry(outcome)) {
        outcome = await _attempt(pending);
        if (_disposed || outcome == null || pending.cancelled) return;
      }
      await _sendOutcome(invocation, outcome);
    } finally {
      pending.timer?.cancel();
      if (identical(_pending[id], pending)) _pending.remove(id);
    }
  }

  Future<DeviceToolOutcome?> _attempt(_PendingCall pending) async {
    final invocation = pending.invocation;
    if (pending.cancelled) return null;
    final completer = Completer<DeviceToolOutcome?>();
    pending.completer = completer;

    final timeoutMs = invocation.timeoutMs > 0 ? invocation.timeoutMs : 120000;
    pending.timer?.cancel();
    // 比协议 timeout 多留 250ms，让原生自己的超时结果先到。
    pending.timer = Timer(Duration(milliseconds: timeoutMs + 250), () {
      if (completer.isCompleted) return;
      completer.complete(
        DeviceToolOutcome.failure(
          DeviceToolError(
            code: 'outcome_unknown',
            message: L10n.tr('bridge-net.s98'),
          ),
          tool: invocation.tool,
        ),
      );
    });

    try {
      await native.invoke(
        invocationId: invocation.invocationId,
        tool: invocation.tool,
        arguments: invocation.arguments,
        timeoutMs: timeoutMs,
      );
      DshLog.w('[device-tools] invoked ${invocation.tool} (waiting result)');
    } catch (error) {
      DshLog.w('[device-tools] invoke threw ${invocation.tool}: $error');
      pending.timer?.cancel();
      if (!completer.isCompleted) {
        completer.complete(_dispatchFailure(invocation, error));
      }
    }

    final outcome = await completer.future;
    DshLog.w(
      '[device-tools] outcome ${invocation.tool} err=${outcome?.errorCode}',
    );
    pending.timer?.cancel();
    pending.completer = null;
    return outcome;
  }

  bool _shouldAutoRetry(DeviceToolOutcome outcome) {
    const noRetry = <String>{
      'unsupported',
      'cancelled',
      'permission_denied',
      'stale_lease',
    };
    if (noRetry.contains(outcome.errorCode)) return false;
    return DeviceToolOutcomePolicy.shouldAutoRetry(outcome);
  }

  DeviceToolOutcome _dispatchFailure(
    DeviceToolInvocation invocation,
    Object error,
  ) {
    if (error is MissingPluginException) {
      return DeviceToolOutcome.failure(
        DeviceToolError(
          code: 'unsupported',
          message: L10n.tr('bridge-net.s97'),
        ),
        tool: invocation.tool,
      );
    }
    final platform = error is PlatformException ? error : null;
    return DeviceToolOutcome.failure(
      DeviceToolError(
        code: platform == null ? 'native_error' : _safeErrorCode(platform.code),
        message: platform == null ? '$error' : (platform.message ?? ''),
      ),
      tool: invocation.tool,
    );
  }

  void _onCancel(DeviceToolCancel cancel) {
    if (_disposed) return;
    final pending = _pending[cancel.invocationId];
    if (pending == null) {
      _cancelledEarly.add(cancel.invocationId);
      if (_cancelledEarly.length > 64) {
        _cancelledEarly.remove(_cancelledEarly.first);
      }
      return;
    }
    pending.cancelled = true;
    pending.timer?.cancel();
    final completer = pending.completer;
    if (completer != null && !completer.isCompleted) {
      completer.complete(null);
    }
    unawaited(_cancelNative(cancel.invocationId));
    unawaited(_sendCancelled(cancel.invocationId));
  }

  Future<void> _cancelNative(String invocationId) async {
    try {
      await native.cancel(invocationId);
    } catch (error) {
      DshLog.w('[device-tools] native cancel failed: $error');
    }
  }

  void _onNativeEvent(DeviceNativeEvent event) {
    if (_disposed) return;
    if (event is DeviceNativeResultEvent) {
      DshLog.w(
        '[device-tools] native ${event.invocationId} ok=${event.result != null} '
        'err=${event.errorCode}',
      );
    }
    switch (event) {
      case final DeviceNativeResultEvent result:
        final pending = _pending[result.invocationId];
        final completer = pending?.completer;
        if (pending != null && completer != null && !completer.isCompleted) {
          completer.complete(result.toOutcome(tool: pending.invocation.tool));
        }
      case final DeviceNativePermissionEvent permission:
        _applyPermission(permission.module, permission.permission);
      case DeviceNativeUnknownEvent():
        break;
    }
  }

  void _applyPermission(String module, String permission) {
    final desc = _description;
    if (desc == null || !desc.supported) return;
    final current = desc.modules[module];
    if (current == null) return;
    _description = DeviceNativeDescription(
      supported: true,
      platform: desc.platform,
      modules: <String, DeviceNativeModule>{
        ...desc.modules,
        module: current.withPermission(permission),
      },
    );
    _notify();
  }

  Future<void> _sendOutcome(
    DeviceToolInvocation invocation,
    DeviceToolOutcome outcome,
  ) async {
    try {
      await controller.sendResult(
        invocationId: invocation.invocationId,
        outcome: _sanitize(outcome),
      );
    } catch (error) {
      DshLog.w('[device-tools] sendResult failed: $error');
    }
  }

  Future<void> _sendCancelled(String invocationId) async {
    try {
      await controller.sendCancelled(invocationId: invocationId);
    } catch (error) {
      DshLog.w('[device-tools] sendCancelled failed: $error');
    }
  }

  // --- 面板动作 ---------------------------------------------------------------

  Future<bool> setModuleEnabled(DeviceToolModule module, bool enabled) async {
    final desc = await ensureDescription();
    if (_disposed || !desc.supported) return false;
    if (enabled) {
      final mod = desc.module(module.wire);
      if (!mod.available) return false;
      if (!mod.granted) {
        if (!await _requestPermissionSafe(module.wire)) {
          _enabledPrefs[module.wire] = false;
          _notify();
          return false;
        }
        await _describeSafe();
      }
    }
    _enabledPrefs[module.wire] = enabled;
    if (!_disposed &&
        gateway.currentState == GatewayState.ready &&
        controller.isSupported) {
      await _register(
        _generation,
        permissionChanges: <String, bool>{module.wire: enabled},
      );
    }
    _notify();
    return true;
  }

  Future<bool> _requestPermissionSafe(String module) async {
    try {
      return await native.requestPermission(module);
    } catch (error) {
      DshLog.w('[device-tools] requestPermission($module) failed: $error');
      return false;
    }
  }

  // --- 工具 -------------------------------------------------------------------

  String _safeErrorCode(String raw) {
    final code = raw.toLowerCase().replaceAll(RegExp(r'[^a-z_]'), '_');
    return (code.isEmpty || code.length > 64) ? 'device_error' : code;
  }

  DeviceToolOutcome _sanitize(DeviceToolOutcome outcome) {
    final error = outcome.error;
    if (error == null) return outcome;
    final code = _safeErrorCode(error.code);
    if (code == error.code) return outcome;
    return DeviceToolOutcome.failure(
      DeviceToolError(code: code, message: error.message),
      tool: outcome.tool,
    );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final sub in <StreamSubscription<Object?>?>[
      _stateSub,
      _rawSub,
      _invokeSub,
      _cancelSub,
      _eventSub,
    ]) {
      unawaited(sub?.cancel() ?? Future<void>.value());
    }
    for (final pending in _pending.values) {
      pending.timer?.cancel();
      final completer = pending.completer;
      if (completer != null && !completer.isCompleted) {
        completer.complete(null);
      }
    }
    _pending.clear();
    super.dispose();
  }
}

class _PendingCall {
  _PendingCall(this.invocation);

  final DeviceToolInvocation invocation;
  Timer? timer;
  Completer<DeviceToolOutcome?>? completer;
  bool cancelled = false;
}
