/// 插件更新的「结果待核实」状态与进度追踪器。
///
/// 单独成文件只为满足「单文件 ≤ 500 行」（AGENTS.md §7）；本文件不含帧调用，
/// 帧入口在 `plugin_frames.dart`，数据模型在 `plugin_models.dart`。
///
/// 语义来源：dsh-remote-bridge `docs/project/API.md:1235-1244`
/// （断线核实纪律）与 `src/host/ws-kernel-frames.ts:104-119`
/// （进度帧只推给发起连接、`step` 四值）。
library;

import 'package:flutter/foundation.dart';

import '../design/l10n.dart';
import 'gateway.dart';
import 'plugin_models.dart';

/// 插件更新的「**结果待核实**」状态（客户端义务，API.md:1235-1244）。
///
/// 桥没有专门的核实帧：更新在飞行中掉线/超时后，**既不能当成功也不能当失败**，
/// 必须重新拉 `pluginCatalog` 以目录里的实际版本为准；且**不允许自动重发**更新
/// （重发等于赌幂等）。
///
/// 以 [RequestException]（code = [errorCode]）抛给上层，便于 UI 统一展示；
/// [retryable] 恒为 false —— 这不是「重试就好」的错误。
class PluginResultPending {
  const PluginResultPending({
    required this.name,
    required this.version,
    this.requestId,
    this.detail = '',
  });

  /// 错误码（[RequestException.code]）。
  static const String errorCode = 'PLUGIN_RESULT_PENDING';

  final String name;
  final String version;

  /// 发起更新的帧 requestId；网关自动铸 id，未知时为 null。
  final String? requestId;

  /// 进入待核实的原因（超时 / 进度帧抢先结算等）。
  final String detail;

  String get message {
    final suffix = detail.isEmpty ? '' : '（$detail）';
    return L10n.tr('bridge-feat.s115', {'name': name, 'version': version}) +
        L10n.tr('bridge-feat.s116', {'suffix': suffix});
  }

  /// 状态的真实性不靠异常文案承载，见 [errorCode]。
  RequestException toException() =>
      RequestException(errorCode, message, retryable: false);
}

/// 插件更新进度追踪器：把桥推送的 `plugin-update-state` 收成可监听的状态。
///
/// 数据源由调用方喂入（[onProgressFrame]），因为 `GatewayClient` 目前没有公开的
/// 原始帧回调；接好网关后用 `gateway 收到 plugin-update-state` 调本方法即可。
/// 只接受同一 `requestId` 的帧（推送只发给发起方，但一个页面可能同时有多次更新），
/// 未指定 [requestId] 时以第一帧为准。
class PluginUpdateProgress extends ChangeNotifier {
  PluginUpdateProgress({String? requestId}) : _requestId = _optional(requestId);

  String? _requestId;
  PluginUpdateStep? _step;
  final List<PluginUpdateState> _history = <PluginUpdateState>[];
  bool _disposed = false;

  /// 正在追踪的更新 requestId；未开始为 null。
  String? get requestId => _requestId;

  /// 最近一步；未开始为 null。
  PluginUpdateStep? get step => _step;

  /// 已收到的进度（按到达顺序，去重连续同一步）。
  List<PluginUpdateState> get history =>
      List<PluginUpdateState>.unmodifiable(_history);

  bool get hasStarted => _step != null;

  /// `restoring` 只表示**开始**恢复，最终以 restore 结果或重连后的目录为准
  /// （API.md:1241）。
  bool get isRestoring => _step == PluginUpdateStep.restoring;

  /// 当前步骤的中文文案。
  String get label => _step?.label ?? L10n.tr('bridge-feat.s117');

  /// 收口一次更新的 requestId（可选；不给时由第一帧决定）。
  void begin([String? requestId]) {
    final trimmed = _optional(requestId);
    if (trimmed != null) _requestId = trimmed;
  }

  /// 喂入一帧（`data` 是 `{requestId, step}`，也容忍整帧 `{kind, data}`）。
  ///
  /// 非法帧（无 requestId / 未知 step / 非本追踪目标）直接忽略，不抛异常 ——
  /// 推送是旁路，坏帧不该打断 UI。
  void onProgressFrame(Map<String, dynamic> data) {
    final payload = _progressPayload(data);
    if (payload == null) return;
    final state = PluginUpdateState.fromJson(payload);
    if (state.requestId.isEmpty || state.step == PluginUpdateStep.unknown) {
      return;
    }
    final expected = _requestId;
    if (expected != null && state.requestId != expected) return;
    _requestId ??= state.requestId;
    if (_history.isNotEmpty && _history.last.step == state.step) return;
    _history.add(state);
    _step = state.step;
    if (!_disposed) notifyListeners();
  }

  /// 清空（换一次更新/页面重建时用）。
  void reset() {
    _history.clear();
    _step = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 进度帧可能被整帧喂进来（`{kind:…, data:{requestId, step}}`），取里层。
Map<String, dynamic>? _progressPayload(Map<String, dynamic> data) {
  final nested = data['data'];
  if (nested is Map) return Map<String, dynamic>.from(nested);
  if (data['step'] is String) return data;
  return null;
}

String? _optional(String? value) {
  final text = value?.trim() ?? '';
  return text.isEmpty ? null : text;
}
