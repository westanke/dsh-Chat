/// 插件管理 WS 帧的**目录 / 版本 / 源 / 豁免**模型（`plugin-catalog` 等帧的 value）。
///
/// 事实来源：dsh-remote-bridge `src/host/bridge/kernel-allowlist.ts:204`；
/// 内核字段以 DSH `dsh-plugin-manager/lib/types/types.d.ts` 为准
/// （`BundleInfo:73-122`、`BundleRowInfo:62-71`、`BundleDetail:361-371`、
/// `PluginVersionList:272-290`、`PluginRegistries:126-131`）。
///
/// 与 `plugin_center.dart` 的 kernel-call 投影（`PluginBundle` / `PluginEntry` /
/// `PluginDetail`）命名区分：这里带 `Summary` / `PluginBundleDetail` 后缀。
library;

import '../design/l10n.dart';
import 'plugin_models.dart';

/// 插件目录里的一行（内核 `BundleRowInfo`，types.d.ts:62-71）。
class PluginEntrySummary {
  const PluginEntrySummary({
    required this.rowId,
    required this.moduleName,
    required this.entryId,
    required this.title,
    required this.raw,
  });

  factory PluginEntrySummary.fromJson(Map<String, dynamic> json) =>
      PluginEntrySummary(
        rowId: _str(json['rowId']),
        moduleName: _str(json['moduleName']),
        entryId: _str(json['entryId']),
        title: _localizedText(_mapOf(json['meta'])?['title']),
        raw: Map<String, dynamic>.from(json),
      );

  final String rowId;
  final String moduleName;
  final String entryId;
  final String title;
  final Map<String, dynamic> raw;

  /// 标题 → 模块名 → 条目 id → rowId。
  String get label {
    if (title.isNotEmpty) return title;
    if (moduleName.isNotEmpty) return moduleName;
    if (entryId.isNotEmpty) return entryId;
    return rowId;
  }

  Map<String, dynamic> toJson() => Map<String, dynamic>.from(raw);
}

/// 插件目录里的一只包（内核 `BundleInfo`，types.d.ts:73-122）。
///
/// 与既有 `plugin_center.dart` 的 `PluginBundle`（kernel-call 投影）区分命名，
/// 同文件同时 import 两者时不撞名。
class PluginBundleSummary {
  const PluginBundleSummary._({
    required this.raw,
    required this.name,
    required this.title,
    required this.description,
    required this.version,
    required this.availability,
    required this.official,
    required this.enabled,
    required this.installed,
    required this.optional,
    required this.removable,
    required this.update,
    required this.readOnlyReason,
    required this.error,
    required this.installSpec,
    required this.installVersion,
    required this.rows,
    required this.overrides,
  });

  factory PluginBundleSummary.fromJson(Map<String, dynamic> json) {
    final meta = _mapOf(json['meta']);
    final target = _mapOf(json['installTarget']);
    final error = _mapOf(json['error']);
    final metaDescription = _localizedText(meta?['description']);
    return PluginBundleSummary._(
      raw: Map<String, dynamic>.from(json),
      name: _str(json['name']),
      title: _localizedText(meta?['title']),
      description: metaDescription.isNotEmpty
          ? metaDescription
          : _str(json['description']),
      version: _str(json['version']),
      availability: _str(json['availability']),
      official: json['official'] == true,
      enabled: json['enabled'] == true,
      installed: json['installed'] == true,
      optional: json['optional'] == true,
      removable: json['removable'] == true,
      update: _strOrNull(json['update']),
      readOnlyReason: _strOrNull(json['readOnlyReason']),
      error: error == null ? null : PluginManagementError.fromJson(error),
      installSpec: target == null ? null : _strOrNull(target['spec']),
      installVersion: target == null ? null : _strOrNull(target['version']),
      rows: _mapList(json['rows'])
          .map(PluginEntrySummary.fromJson)
          .toList(growable: false),
      overrides: _strList(json['overrides']),
    );
  }

  final Map<String, dynamic> raw;
  final String name;
  final String title;
  final String description;

  /// 已安装版本（`availability=installation` 时才有）。
  final String version;

  /// `installation` / `profile` / `missing`。
  final String availability;
  final bool official;
  final bool enabled;
  final bool installed;
  final bool optional;
  final bool removable;

  /// `registry` / `git`：有更新来源时才非空。
  final String? update;
  final String? readOnlyReason;
  final PluginManagementError? error;

  /// 内核安装目标（`installTarget.spec` / `.version`）。
  final String? installSpec;
  final String? installVersion;
  final List<PluginEntrySummary> rows;
  final List<String> overrides;

  bool get updateAvailable => update != null;

  /// 允许在手机上管理（只读原因、管理错误、包缺失 → false）。
  bool get manageable =>
      readOnlyReason == null && error == null && availability != 'missing';

  String get displayTitle => title.isNotEmpty ? title : name;

  Map<String, dynamic> toJson() => Map<String, dynamic>.from(raw);
}

/// `plugin-catalog` 的应答（内核 `listBundles() → BundleInfo[]`）。
///
/// 容错：值可能是裸数组，也可能被包成 `{bundles|items|plugins|data: [...]}`。
class PluginCatalog {
  const PluginCatalog._({required this.bundles, required this.raw});

  factory PluginCatalog.fromValue(Object? value) {
    final raw = value is Map
        ? Map<String, dynamic>.from(value)
        : <String, dynamic>{'bundles': value};
    final list = value is List
        ? value
        : (raw['bundles'] ?? raw['items'] ?? raw['plugins'] ?? raw['data']);
    final bundles = <PluginBundleSummary>[];
    if (list is List) {
      for (final item in list) {
        final map = _mapOf(item);
        if (map == null) continue;
        final bundle = PluginBundleSummary.fromJson(map);
        if (bundle.name.isNotEmpty) bundles.add(bundle);
      }
    }
    return PluginCatalog._(
      bundles: List<PluginBundleSummary>.unmodifiable(bundles),
      raw: raw,
    );
  }

  factory PluginCatalog.fromJson(Map<String, dynamic> json) =>
      PluginCatalog.fromValue(json);

  final List<PluginBundleSummary> bundles;
  final Map<String, dynamic> raw;

  bool get isEmpty => bundles.isEmpty;

  /// 有更新可装的包。
  List<PluginBundleSummary> get updatable =>
      bundles.where((b) => b.updateAvailable).toList(growable: false);

  PluginBundleSummary? byName(String name) {
    for (final bundle in bundles) {
      if (bundle.name == name) return bundle;
    }
    return null;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    ...raw,
    'bundles': <Map<String, dynamic>>[
      for (final bundle in bundles) bundle.toJson(),
    ],
  };
}

/// `plugin-detail` 的应答（内核 `BundleDetail`，types.d.ts:361-371）。
class PluginBundleDetail {
  const PluginBundleDetail._({required this.raw});

  factory PluginBundleDetail.fromJson(Map<String, dynamic> json) =>
      PluginBundleDetail._(raw: Map<String, dynamic>.from(json));

  final Map<String, dynamic> raw;

  bool get found =>
      _str(raw['status']) == 'found' || _str(raw['markdown']).isNotEmpty;

  /// `locale` / `readme`。
  String get origin => _str(raw['origin']);
  String get path => _str(raw['path']);
  String get markdown => _str(raw['markdown']);
  bool get hasMarkdown => found && markdown.trim().isNotEmpty;

  Map<String, dynamic> toJson() => Map<String, dynamic>.from(raw);
}

/// 某个包的一个已发布版本（内核 `PluginVersion`，types.d.ts:256-270）。
class PluginVersionInfo {
  const PluginVersionInfo._({required this.raw});

  factory PluginVersionInfo.fromJson(Map<String, dynamic> json) =>
      PluginVersionInfo._(raw: Map<String, dynamic>.from(json));

  final Map<String, dynamic> raw;

  String get version => _str(raw['version']);
  String? get publishedAt => _strOrNull(raw['publishedAt']);
  List<String> get tags => _strList(raw['tags']);
  bool get prerelease => raw['prerelease'] == true;
  String? get deprecated => _strOrNull(raw['deprecated']);
  bool get bundle => raw['bundle'] == true;

  Map<String, dynamic> toJson() => Map<String, dynamic>.from(raw);
}

/// `plugin-versions` 的应答（内核 `PluginVersionList`，types.d.ts:272-290）。
///
/// 两种 `status`：`listed`（带 versions）与 `refused`（带 problem/reason）。
class PluginVersionList {
  const PluginVersionList._({
    required this.raw,
    required this.versions,
    required this.attempts,
  });

  factory PluginVersionList.fromJson(Map<String, dynamic> json) =>
      PluginVersionList._(
        raw: Map<String, dynamic>.from(json),
        versions: _mapList(json['versions'])
            .map(PluginVersionInfo.fromJson)
            .toList(growable: false),
        attempts: _mapList(json['attempts']),
      );

  final Map<String, dynamic> raw;
  final List<PluginVersionInfo> versions;

  /// 源查询尝试（内核 `RegistryAttempt[]`），形状稳定前原样保留。
  final List<Map<String, dynamic>> attempts;

  String get status => _str(raw['status']);
  bool get listed => status == 'listed';
  String? get problem => _strOrNull(raw['problem']);
  String get reason => _str(raw['reason']);
  bool get installed => raw['installed'] == true;
  String get registry => _registryText(raw['registry']);
  int get omitted => _intOf(raw['omitted']) ?? 0;

  Map<String, dynamic> toJson() => Map<String, dynamic>.from(raw);
}

/// `plugin-registries` 的应答（内核 `PluginRegistries`，types.d.ts:126-131）。
class PluginRegistriesConfig {
  const PluginRegistriesConfig._({required this.raw});

  factory PluginRegistriesConfig.fromJson(Map<String, dynamic> json) =>
      PluginRegistriesConfig._(raw: Map<String, dynamic>.from(json));

  final Map<String, dynamic> raw;

  /// 显式配置的源；未配置为 null。
  String? get registry {
    final text = _registryText(raw['registry']);
    return text.isEmpty ? null : text;
  }

  List<String> get fallbackRegistries => _strList(raw['fallbackRegistries']);

  String? get resolved {
    final text = _registryText(raw['resolved']);
    return text.isEmpty ? null : text;
  }

  Map<String, dynamic> toJson() => Map<String, dynamic>.from(raw);
}

/// `plugin-version-exemptions` 的应答：`{exemptions:{包名:[版本…]}, warnings}`。
class PluginVersionExemptions {
  const PluginVersionExemptions._({
    required this.exemptions,
    required this.warnings,
  });

  factory PluginVersionExemptions.fromJson(Map<String, dynamic> json) {
    final exemptions = <String, List<String>>{};
    final raw = _mapOf(json['exemptions']);
    if (raw != null) {
      for (final entry in raw.entries) {
        final versions = _strList(entry.value);
        if (versions.isNotEmpty) exemptions[entry.key] = versions;
      }
    }
    return PluginVersionExemptions._(
      exemptions: Map<String, List<String>>.unmodifiable(exemptions),
      warnings: _strList(json['warnings']),
    );
  }

  final Map<String, List<String>> exemptions;
  final List<String> warnings;

  bool get isEmpty => exemptions.isEmpty;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'exemptions': <String, List<String>>{
      for (final entry in exemptions.entries) entry.key: entry.value,
    },
    'warnings': warnings,
  };
}

/// `plugin-install-cancel` 的应答（内核 `PluginInstallCancellation`）。
class PluginInstallCancellation {
  const PluginInstallCancellation._({required this.raw});

  factory PluginInstallCancellation.fromJson(Map<String, dynamic> json) =>
      PluginInstallCancellation._(raw: Map<String, dynamic>.from(json));

  final Map<String, dynamic> raw;

  /// `cancelled` / `too-late` / `not-running`。
  String get status => _str(raw['status']);
  bool get cancelled => status == 'cancelled';

  /// 取消到得太晚，安装已经跑完。
  bool get tooLate => status == 'too-late';
  bool get notRunning => status == 'not-running';

  String get label => switch (status) {
    'cancelled' => L10n.tr('bridge-feat.s30'),
    'too-late' => L10n.tr('bridge-feat.s112'),
    'not-running' => L10n.tr('bridge-feat.s113'),
    _ => status.isEmpty ? L10n.tr('bridge-feat.s114') : status,
  };

  Map<String, dynamic> toJson() => Map<String, dynamic>.from(raw);
}

// ── 容错解析小工具（与 plugin_models.dart 同口径，独立一份避免跨库私有依赖） ──

String _str(Object? value) => value is String ? value.trim() : '';

String? _strOrNull(Object? value) {
  final text = _str(value);
  return text.isEmpty ? null : text;
}

int? _intOf(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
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

/// 本地化文本：字符串原样；`{zh-cn, en, …}` 按中文优先取一个。
String _localizedText(Object? value) {
  if (value is String) return value.trim();
  if (value is! Map) return '';
  for (final preferred in const <String>['zh-cn', 'zh-hans', 'zh', 'en']) {
    for (final entry in value.entries) {
      if (entry.key.toString().toLowerCase() != preferred) continue;
      final text = _str(entry.value);
      if (text.isNotEmpty) return text;
    }
  }
  for (final entry in value.entries) {
    final text = _str(entry.value);
    if (text.isNotEmpty) return text;
  }
  return '';
}
