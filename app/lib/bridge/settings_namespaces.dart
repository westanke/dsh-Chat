/// 插件设置命名空间：读写都走 `/ws/mobile` 帧（3.0.0 REST 退役）。
///
/// - 读：`settings-namespaces` 帧（`settings-namespaces-v1`，与退役的
///   `GET /api/v1/settings/namespaces` 同形：secret 脱敏、逐条标 writable）。
/// - 写：`plugin-settings-mutate` 帧，带 `expectedRevision` 做 CAS（缺 revision 即拒）。
///
/// 内核的命名空间写入只放行两类：`ui-*` 与 `*locale`（bridge
/// `src/host/bridge/kernel-allowlist.ts` 的 `settings/mutate` 白名单）。
/// 客户端在列表里先筛一遍，避免用户点了才吃到 403。
///
/// 依赖方向：本文件属 `bridge/`，不 import `ui/`；文案走 [L10n]。
library;

import 'dart:convert';

import '../design/l10n.dart';
import 'capabilities.dart';
import 'gateway.dart';
import 'plugin_frames.dart' show PluginFrames;
import 'plugin_models.dart' show PluginSettingsOp;

/// 一个设置命名空间的当前值（`settings-namespaces` 帧的条目）。
class SettingsNamespaceEntry {
  const SettingsNamespaceEntry({
    required this.ns,
    required this.revision,
    required this.writable,
    required this.value,
    this.reason = '',
  });

  factory SettingsNamespaceEntry.fromJson(Map<String, dynamic> json) {
    final rawNs = json['ns'];
    final rawRevision = json['revision'];
    return SettingsNamespaceEntry(
      ns: rawNs is String ? rawNs : '',
      revision: rawRevision is int ? rawRevision : 0,
      writable: json['writable'] == true,
      value: json['value'],
      reason: _reasonText(json['reason']),
    );
  }

  final String ns;

  /// CAS 令牌：写回时必须原样带回，否则桥拒绝（`expectedRevision`）。
  final int revision;
  final bool writable;
  final Object? value;

  /// 不可写时的原因（桥原样透传内核的 `reason`），只用于展示。
  final String reason;

  /// `value` 的 map 投影：命名空间文档约定是对象，非对象按空对象处理，
  /// 这样 JSON 编辑器的初值与 diff 都有确定形状。
  Map<String, dynamic> get valueMap {
    final raw = value;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{};
  }

  static String _reasonText(Object? raw) {
    if (raw is String) return raw;
    if (raw is Map) {
      final code = raw['code'];
      final message = raw['message'];
      if (message is String && message.isNotEmpty) return message;
      if (code is String) return code;
    }
    return '';
  }
}

/// `settings-namespaces` 帧的应答（`{writable, namespaces}`）。
class SettingsNamespacesView {
  const SettingsNamespacesView({
    required this.writable,
    required this.namespaces,
  });

  factory SettingsNamespacesView.fromJson(Map<String, dynamic> json) {
    final list = json['namespaces'];
    final entries = <SettingsNamespaceEntry>[];
    if (list is List) {
      for (final item in list) {
        if (item is! Map) continue;
        final entry = SettingsNamespaceEntry.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (entry.ns.isNotEmpty) entries.add(entry);
      }
    }
    return SettingsNamespacesView(
      writable: json['writable'] == true,
      namespaces: List<SettingsNamespaceEntry>.unmodifiable(entries),
    );
  }

  /// 整个设置面是否可写（内核 settings 服务的总闸）。
  final bool writable;
  final List<SettingsNamespaceEntry> namespaces;

  /// 手机端可编辑的那部分：`ui-*` 或 `*locale`，且内核标了可写。
  ///
  /// 排序只按名字，保持稳定；调用方不要再按「是否插件自带」分类 ——
  /// 内核不回命名空间归属，猜出来的分类一定是错的。
  List<SettingsNamespaceEntry> get editable {
    final list = namespaces
        .where((entry) => entry.writable && isEditableNamespace(entry.ns))
        .toList(growable: false);
    final sorted = List<SettingsNamespaceEntry>.of(list)
      ..sort((a, b) => a.ns.compareTo(b.ns));
    return List<SettingsNamespaceEntry>.unmodifiable(sorted);
  }
}

/// 内核允许手机端写的那两类命名空间（与桥的白名单同一判据）。
bool isEditableNamespace(String ns) =>
    ns.startsWith('ui-') || ns.endsWith('locale');

/// 命名空间写入的 App 侧入口。
extension SettingsNamespacesApi on GatewayClient {
  /// 读侧能力位（`settings-namespaces-v1`）。
  bool get settingsNamespacesAvailable =>
      hasCapability(DsCapabilities.settingsNamespaces);

  /// 3.0.0 起配对即全权限，不再按 scope 置灰；写帧判据由主机裁决。
  bool get settingsWriteAvailable => true;

  /// 列出设置命名空间。
  Future<SettingsNamespacesView> settingsNamespaces() async {
    if (!settingsNamespacesAvailable) {
      throw RequestException('NOT_SUPPORTED', L10n.tr('bridge-feat.s195'));
    }
    final raw = await request('settings-namespaces', const <String, dynamic>{});
    return SettingsNamespacesView.fromJson(raw);
  }

  /// 把一个命名空间写回内核（CAS），返回写入后的条目。
  ///
  /// 失败时抛 [RequestException]：`not writable` / 冲突（`expectedRevision`
  /// 过期）由桥给结构化错误码，调用方按 [RequestException.code] 决定是否重读。
  Future<SettingsNamespaceEntry> mutateSettingsNamespace({
    required SettingsNamespaceEntry entry,
    required List<PluginSettingsOp> ops,
  }) async {
    final updated = await pluginSettingsMutate(
      ns: entry.ns,
      expectedRevision: entry.revision,
      ops: ops,
    );
    return SettingsNamespaceEntry.fromJson(updated);
  }
}

/// 计算一次编辑要发的写入操作：**只比顶层键**。
///
/// 为什么只比顶层：`settings/mutate` 是路径寻址（`path: string[]`），而手机上的
/// 编辑器是「整份命名空间 JSON」的文本框。顶层比较让「改了哪个键」可解释，
/// 也避免为嵌套结构生成一串 path 后顺序错乱；插件设置文档基本是扁平的
/// 键值集合（`:24` 的注释也这么描述）。
///
/// 超过 [maxOps] 抛 `BAD_REQUEST`（桥上限 32，见 `ws-plugin-settings.ts`）。
/// 值相等按 `jsonEncode` 比较：命名空间文档是纯 JSON，没有顺序敏感结构。
List<PluginSettingsOp> settingsNamespaceDiff(
  Map<String, dynamic> before,
  Map<String, dynamic> after, {
  int maxOps = 32,
}) {
  final ops = <PluginSettingsOp>[];
  for (final key in before.keys) {
    if (!after.containsKey(key)) {
      ops.add(PluginSettingsOp.unset(<String>[key]));
    } else if (!_sameJson(before[key], after[key])) {
      ops.add(PluginSettingsOp.set(<String>[key], after[key]));
    }
  }
  for (final key in after.keys) {
    if (!before.containsKey(key)) {
      ops.add(PluginSettingsOp.set(<String>[key], after[key]));
    }
  }
  if (ops.length > maxOps) {
    throw RequestException(
      'BAD_REQUEST',
      L10n.tr('bridge-feat.s197', <String, String>{'max': '$maxOps'}),
    );
  }
  return List<PluginSettingsOp>.unmodifiable(ops);
}

bool _sameJson(Object? a, Object? b) {
  if (a is Map || a is List || b is Map || b is List) {
    return jsonEncode(a) == jsonEncode(b);
  }
  return a == b;
}
