/// 插件管理 WS 帧（`plugin-*`）的**结果模型**：更新 / 变更 / 安装 / 检查 / 设置操作。
///
/// 事实来源（dsh-remote-bridge，只读）：
/// - `src/host/bridge/kernel-allowlist.ts:204` 的 `KERNEL_FRAME_CALLS`；
/// - `src/host/ws-kernel-frames.ts:96-100`：统一应答 `{ok:true,value}` /
///   `{ok:false,error}`，`requestId` 原样回显；
/// - `src/host/ws-plugin-settings.ts`：`plugin-settings-mutate` 的 CAS 语义。
/// 内核字段以 DSH `dsh-plugin-manager/lib/types/types.d.ts` 为准（行号见各类注释）。
///
/// 目录 / 版本 / 源 / 豁免的列表模型在 `plugin_catalog.dart`；发帧与能力门控在
/// `plugin_frames.dart`。容错口径：缺字段或类型不符降级为 null / 空值 / [unknown]，
/// `toJson()` 原样回写 `raw`，未识别字段不丢。
library;

import '../design/l10n.dart';

enum PluginUpdateStep {
  checking('checking', 'bridge-feat.s17'),
  removing('removing', 'bridge-feat.s18'),
  installing('installing', 'bridge-feat.s19'),
  restoring('restoring', 'bridge-feat.s20'),
  unknown('unknown', 'bridge-feat.s21');

  const PluginUpdateStep(this.wire, this._labelKey);
  final String wire;
  final String _labelKey;

  /// 本地化名称（列表行直接用）。
  String get label => L10n.tr(_labelKey);

  static PluginUpdateStep fromWire(Object? raw) =>
      _enumFromWire(values, (v) => v.wire, raw, unknown);
}

/// 外层更新结果的阶段（`PluginUpdateResult.step`，types.d.ts:320-326）。
///
/// 注意与 [PluginUpdateStep] 不是一套词：外层是名词式 check/remove/install，
/// 推送是进行式 checking/removing/installing。
enum PluginUpdatePhase {
  check('check', 'bridge-feat.s22'),
  remove('remove', 'bridge-feat.s23'),
  install('install', 'bridge-feat.s24'),
  unknown('unknown', 'bridge-feat.s25');

  const PluginUpdatePhase(this.wire, this._labelKey);
  final String wire;
  final String _labelKey;

  /// 本地化名称（列表行直接用）。
  String get label => L10n.tr(_labelKey);

  static PluginUpdatePhase fromWire(Object? raw) =>
      _enumFromWire(values, (v) => v.wire, raw, unknown);
}

/// 变更的应用结果（`ChangeResult.application`，types.d.ts:159-188）。
///
/// `restart-required` 要提示重启 DSH 再重查目录（API.md:1230）；出现在 `restore`
/// 里的 `failed` 表示「旧版本也没了」（API.md:1232-1233）。
enum PluginApplication {
  applied('applied', 'bridge-feat.s26'),
  restartRequired('restart-required', 'bridge-feat.s27'),
  overridden('overridden', 'bridge-feat.s28'),
  failed('failed', 'bridge-feat.s29'),
  cancelled('cancelled', 'bridge-feat.s30'),
  unknown('unknown', 'bridge-feat.s31');

  const PluginApplication(this.wire, this._labelKey);
  final String wire;
  final String _labelKey;

  /// 本地化名称（列表行直接用）。
  String get label => L10n.tr(_labelKey);

  static PluginApplication fromWire(Object? raw) =>
      _enumFromWire(values, (v) => v.wire, raw, unknown);
}

/// 变更发生在哪个阶段（`ChangeResult.stage`）。
enum ChangeStage {
  install('install', 'bridge-feat.s24'),
  enable('enable', 'bridge-feat.s32'),
  remove('remove', 'bridge-feat.s23'),
  unknown('unknown', 'bridge-feat.s33');

  const ChangeStage(this.wire, this._labelKey);
  final String wire;
  final String _labelKey;

  /// 本地化名称（列表行直接用）。
  String get label => L10n.tr(_labelKey);

  static ChangeStage fromWire(Object? raw) =>
      _enumFromWire(values, (v) => v.wire, raw, unknown);
}

/// `plugin-update-state` 的一步进度（ws-kernel-frames.ts:111-119）。
///
/// `requestId` 是发起这次更新的**原请求** id，不是新 id。
class PluginUpdateState {
  const PluginUpdateState({
    required this.requestId,
    required this.step,
    this.raw = const <String, dynamic>{},
  });

  factory PluginUpdateState.fromJson(Map<String, dynamic> json) =>
      PluginUpdateState(
        requestId: _str(json['requestId']),
        step: PluginUpdateStep.fromWire(json['step']),
        raw: Map<String, dynamic>.from(json),
      );

  final String requestId;
  final PluginUpdateStep step;
  final Map<String, dynamic> raw;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'requestId': requestId,
    'step': raw['step'] is String ? raw['step'] : step.wire,
  };
}

/// 内核 `ManagementError`（types.d.ts:40-44）的投影。
class PluginManagementError {
  const PluginManagementError({
    required this.code,
    required this.diagnostic,
    required this.incompatible,
    required this.raw,
  });

  factory PluginManagementError.fromJson(Map<String, dynamic> json) =>
      PluginManagementError(
        code: _str(json['code']),
        diagnostic: _str(json['diagnostic']),
        incompatible: _mapList(json['incompatible']),
        raw: Map<String, dynamic>.from(json),
      );

  final String code;
  final String diagnostic;

  /// 不兼容插件清单（`IncompatiblePlugin[]`，形状随内核演进，原样保留）。
  final List<Map<String, dynamic>> incompatible;
  final Map<String, dynamic> raw;

  String get displayText => diagnostic.isNotEmpty ? diagnostic : code;

  Map<String, dynamic> toJson() => Map<String, dynamic>.from(raw);
}

/// 一次插件变更的**内层**结果（内核 `ChangeResult`，types.d.ts:159-188）。
class ChangeResult {
  const ChangeResult._({
    required this.raw,
    required this.changed,
    required this.application,
    required this.restartReason,
    required this.stage,
    required this.target,
    required this.enabled,
    required this.error,
    required this.warnings,
    required this.packageResult,
    required this.bundle,
    required this.version,
    required this.pendingBuilds,
    required this.approvedBuilds,
    required this.failedAt,
  });

  factory ChangeResult.fromJson(Map<String, dynamic> json) {
    final error = _mapOf(json['error']);
    return ChangeResult._(
      raw: Map<String, dynamic>.from(json),
      changed: json['changed'] == true,
      application: PluginApplication.fromWire(json['application']),
      restartReason: _strOrNull(json['restartReason']),
      stage: ChangeStage.fromWire(json['stage']),
      target: _str(json['target']),
      enabled: _boolOf(json['enabled']),
      error: error == null ? null : PluginManagementError.fromJson(error),
      warnings: _strList(json['warnings']),
      packageResult: _mapOf(json['packageResult']),
      bundle: _strOrNull(json['bundle']),
      version: _strOrNull(json['version']),
      pendingBuilds: _strList(json['pendingBuilds']),
      approvedBuilds: _strList(json['approvedBuilds']),
      failedAt: _strOrNull(json['failedAt']),
    );
  }

  /// 应答缺 `result` 时的占位（展示未知，不崩）。
  static const ChangeResult empty = ChangeResult._(
    raw: <String, dynamic>{},
    changed: false,
    application: PluginApplication.unknown,
    restartReason: null,
    stage: ChangeStage.unknown,
    target: '',
    enabled: null,
    error: null,
    warnings: <String>[],
    packageResult: null,
    bundle: null,
    version: null,
    pendingBuilds: <String>[],
    approvedBuilds: <String>[],
    failedAt: null,
  );

  final Map<String, dynamic> raw;
  final bool changed;
  final PluginApplication application;

  /// `no-hmr`/`package-moved`/`host-module`/`unmanaged-plugin`/`module-comparison`
  /// （types.d.ts:52）。
  final String? restartReason;
  final ChangeStage stage;

  /// 变更目标（包名 / 插件 id / bundle 名，随 stage 而定）。
  final String target;
  final bool? enabled;
  final PluginManagementError? error;
  final List<String> warnings;

  /// 内核 `PackageResult`，形状未定型，原样保留。
  final Map<String, dynamic>? packageResult;
  final String? bundle;
  final String? version;
  final List<String> pendingBuilds;
  final List<String> approvedBuilds;

  /// `registry` / `spec-host`：失败发生在哪一段。
  final String? failedAt;

  bool get applied => application == PluginApplication.applied;
  bool get needsRestart => application == PluginApplication.restartRequired;
  bool get overridden => application == PluginApplication.overridden;
  bool get failed => application == PluginApplication.failed;
  bool get cancelled => application == PluginApplication.cancelled;
  bool get hasError => error != null;

  /// 一句话结果（列表行直接用）。
  String get summary {
    if (needsRestart) {
      final reason = restartReason;
      return reason == null || reason.isEmpty
          ? L10n.tr('bridge-feat.s34')
          : L10n.tr('bridge-feat.s35', {'reason': reason});
    }
    if (failed) {
      final detail = error?.displayText ?? '';
      return detail.isEmpty
          ? L10n.tr('bridge-feat.s29')
          : L10n.tr('bridge-feat.s36', {'detail': detail});
    }
    return application.label;
  }

  Map<String, dynamic> toJson() => Map<String, dynamic>.from(raw);
}

/// 两层更新结果的**外层**（内核 `PluginUpdateResult`，types.d.ts:320-326）。
///
/// [restore] 只在「目标安装失败/被取消且旧版本已被移除」时出现；
/// [restoreFailed] 为真表示**旧版本也没了**，UI 必须显式提示（API.md:1232-1233）。
class PluginUpdateResult {
  const PluginUpdateResult._({
    required this.raw,
    required this.from,
    required this.to,
    required this.step,
    required this.result,
    required this.restore,
  });

  factory PluginUpdateResult.fromJson(Map<String, dynamic> json) {
    final result = _mapOf(json['result']);
    final restore = _mapOf(json['restore']);
    return PluginUpdateResult._(
      raw: Map<String, dynamic>.from(json),
      from: _str(json['from']),
      to: _str(json['to']),
      step: PluginUpdatePhase.fromWire(json['step']),
      result: result == null
          ? ChangeResult.empty
          : ChangeResult.fromJson(result),
      restore: restore == null ? null : ChangeResult.fromJson(restore),
    );
  }

  final Map<String, dynamic> raw;
  final String from;
  final String to;
  final PluginUpdatePhase step;
  final ChangeResult result;

  /// 回滚结果；未触发回滚为 null。
  final ChangeResult? restore;

  /// 旧版本回滚也失败 —— 最坏结局，必须显式告知用户。
  bool get restoreFailed => restore?.application == PluginApplication.failed;

  bool get restoreAttempted => restore != null;

  /// 目标版本是否已装上（`restart-required` 也算装上）。
  bool get targetInstalled =>
      result.applied || result.needsRestart || result.overridden;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'from': from,
    'to': to,
    'step': step.wire,
    'result': result.toJson(),
    if (restore != null) 'restore': restore!.toJson(),
  };
}

/// `plugin-install` 的结果。
///
/// 内核 `installBundle` 只回 `ChangeResult`；这里额外记住手机的 `installId`
/// （= 内核 `options.requestId`，kernel-allowlist.ts:212-226），供
/// `plugin-install-status` / `plugin-install-cancel` 关联同一次安装。
class PluginInstallResult {
  const PluginInstallResult._({
    required this.raw,
    required this.installId,
    required this.requestId,
    required this.result,
  });

  factory PluginInstallResult.fromJson(
    Map<String, dynamic> json, {
    String? installId,
  }) {
    final nested = _mapOf(json['result']);
    return PluginInstallResult._(
      raw: Map<String, dynamic>.from(json),
      installId:
          _strOrNull(installId) ??
          _strOrNull(json['installId']) ??
          _strOrNull(json['requestId']),
      requestId: _strOrNull(json['requestId']),
      result: ChangeResult.fromJson(nested ?? json),
    );
  }

  final Map<String, dynamic> raw;
  final String? installId;
  final String? requestId;
  final ChangeResult result;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'result': result.toJson(),
    if (installId != null) 'installId': installId,
    if (requestId != null) 'requestId': requestId,
  };
}

/// `plugin-inspect` 的应答（内核 `PluginSpecInspection`，types.d.ts:226-246）。
///
/// 是 accepted | refused 联合：按 [accepted] 读对应字段，另一侧字段为空。
class PluginInspection {
  const PluginInspection._({required this.raw});

  factory PluginInspection.fromJson(Map<String, dynamic> json) =>
      PluginInspection._(raw: Map<String, dynamic>.from(json));

  final Map<String, dynamic> raw;

  bool get accepted => _str(raw['status']) == 'accepted';
  bool get refused => _str(raw['status']) == 'refused';

  /// `registry` / `path` / `git` / `tarball`。
  String get kind => _str(raw['kind']);
  String get name => _str(raw['name']);
  String get version => _str(raw['version']);
  String get description => _str(raw['description']);

  /// 是否 bundle；内核给 null 表示「不知道」。
  bool? get bundle => raw['bundle'] is bool ? raw['bundle'] as bool : null;
  String get registry => _registryText(raw['registry']);
  String? get host => _strOrNull(raw['host']);

  /// `invalid-spec`/`already-installed`/`not-found`/`not-a-package`/
  /// `not-a-bundle`/`network`/`unknown`。
  String get problem => _str(raw['problem']);
  String get reason => _str(raw['reason']);
  List<Map<String, dynamic>> get registries => _mapList(raw['registries']);

  String get problemLabel => switch (problem) {
    'invalid-spec' => L10n.tr('bridge-feat.s37'),
    'already-installed' => L10n.tr('bridge-feat.s38'),
    'not-found' => L10n.tr('bridge-feat.s39'),
    'not-a-package' => L10n.tr('bridge-feat.s40'),
    'not-a-bundle' => L10n.tr('bridge-feat.s41'),
    'network' => L10n.tr('bridge-feat.s42'),
    _ => reason.isNotEmpty ? reason : L10n.tr('bridge-feat.s43'),
  };

  Map<String, dynamic> toJson() => Map<String, dynamic>.from(raw);
}

/// `plugin-settings-mutate` 的一次操作（`{op:'set'|'unset', path, value?}`）。
///
/// `ops` 1–100 条、`expectedRevision` 必填（CAS），见 `API.md:1218`。
class PluginSettingsOp {
  const PluginSettingsOp({required this.op, required this.path, this.value});

  factory PluginSettingsOp.set(List<String> path, Object? value) =>
      PluginSettingsOp(op: 'set', path: path, value: value);

  factory PluginSettingsOp.unset(List<String> path) =>
      PluginSettingsOp(op: 'unset', path: path);

  factory PluginSettingsOp.fromJson(Map<String, dynamic> json) =>
      PluginSettingsOp(
        op: _str(json['op']),
        path: _strList(json['path']),
        value: json['value'],
      );

  final String op;
  final List<String> path;
  final Object? value;

  bool get isSet => op == 'set';
  bool get isUnset => op == 'unset';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'op': op,
    'path': path,
    if (isSet) 'value': value,
  };
}

// ── 容错解析小工具（协议字段随内核演进，缺/错类型一律降级，不抛） ──

T _enumFromWire<T>(
  List<T> values,
  String Function(T) wireOf,
  Object? raw,
  T fallback,
) {
  if (raw is String) {
    final text = raw.trim().toLowerCase();
    for (final value in values) {
      if (wireOf(value) == text) return value;
    }
  }
  return fallback;
}

String _str(Object? value) => value is String ? value.trim() : '';

String? _strOrNull(Object? value) {
  final text = _str(value);
  return text.isEmpty ? null : text;
}

bool? _boolOf(Object? value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  return null;
}

Map<String, dynamic>? _mapOf(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

List<Map<String, dynamic>> _mapList(Object? value) {
  if (value is! List) return const <Map<String, dynamic>>[];
  final out = <Map<String, dynamic>>[];
  for (final item in value) {
    final map = _mapOf(item);
    if (map != null) out.add(map);
  }
  return out;
}

List<String> _strList(Object? value) {
  if (value is! List) return const <String>[];
  return <String>[
    for (final item in value)
      if (item is String && item.trim().isNotEmpty) item.trim(),
  ];
}

/// `Registry` 可能是字符串，也可能是 `{url|name}`；只取一个可展示标识。
String _registryText(Object? value) {
  if (value is String) return value.trim();
  final map = _mapOf(value);
  if (map == null) return '';
  final url = _str(map['url']);
  return url.isNotEmpty ? url : _str(map['name']);
}
