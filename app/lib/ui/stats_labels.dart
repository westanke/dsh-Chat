/// 会话统计的中文标签与单位换算（对照 asulada/dsh-chat 的
/// `ui/stats_sheet.dart` 里的 `statLabel` / `statValue` 一组纯函数）。
///
/// 桥把内核的 session-stats 原样透传，键名（`llmMs` / `cacheReadTokens`…）
/// 直接铺到手机界面上对用户不友好；这里只做「已知键给中文、未知键按
/// camelCase 拆词」，不改桥的契约。纯函数，单测 `test/stats_labels_test.dart`。
library;

import '../design/l10n.dart';

/// 已知键的标签（随界面语言变化，用 getter 保证每次取当前语言）。
Map<String, String> get statLabels => <String, String>{
  'turns': L10n.tr('ui-schedule.s28'),
  'steps': L10n.tr('ui-schedule.s29'),
  'llmMs': L10n.tr('ui-schedule.s30'),
  'toolMs': L10n.tr('ui-schedule.s31'),
  'ttftMs': L10n.tr('ui-schedule.s32'),
  'ttftSteps': L10n.tr('ui-schedule.s33'),
  'decodeMs': L10n.tr('ui-schedule.s34'),
  'decodeTokens': L10n.tr('ui-schedule.s35'),
  'uncachedInputTokens': L10n.tr('ui-schedule.s36'),
  'inputTokens': L10n.tr('ui-schedule.s37'),
  'outputTokens': L10n.tr('ui-schedule.s38'),
  'totalTokens': L10n.tr('ui-schedule.s39'),
  'cacheReadTokens': L10n.tr('ui-schedule.s40'),
  'cacheWriteTokens': L10n.tr('ui-schedule.s41'),
  'cacheHitRate': L10n.tr('ui-schedule.s42'),
  'reasoningTokens': L10n.tr('ui-schedule.s43'),
  'pressureTokens': L10n.tr('ui-schedule.s44'),
  'usedPercent': L10n.tr('ui-schedule.s45'),
  'projectedTokens': L10n.tr('ui-schedule.s46'),
  'contextWindow': L10n.tr('ui-schedule.s47'),
};

/// 键 → 中文（未知键按 camelCase 拆词：`fooBarBaz` → `Foo Bar Baz`）。
String statLabel(String key) {
  final known = statLabels[key];
  if (known != null) return known;
  final out = StringBuffer();
  for (var i = 0; i < key.length; i++) {
    final ch = key[i];
    final upper = ch.toUpperCase() == ch && ch.toLowerCase() != ch;
    if (upper && i > 0) out.write(' ');
    out.write(i == 0 ? ch.toUpperCase() : ch);
  }
  return out.toString();
}

/// 值 → 展示串：毫秒转时长、Token/上下文转 k/m、百分数带 %。
String statValue(String key, String raw) {
  final n = int.tryParse(raw);
  if (n == null) return raw; // 布尔（是/否）等原样
  if (key.endsWith('Ms')) return formatStatDuration(n);
  if (key == 'contextWindow' || key.endsWith('Tokens')) {
    return formatTokenCount(n);
  }
  if (key == 'usedPercent') return '$n%';
  return raw;
}

/// `850` → `850 ms`；`12500` → `12.5 s`；`95000` → `1 分 35 秒`。
String formatStatDuration(int ms) {
  if (ms < 1000) return '$ms ms';
  final seconds = ms / 1000;
  if (seconds < 60) return '${seconds.toStringAsFixed(1)} s';
  final minutes = seconds ~/ 60;
  final rest = (seconds - minutes * 60).round();
  if (minutes < 60) {
    return L10n.tr('ui-schedule.s48', {'minutes': minutes, 'rest': rest});
  }
  final hours = minutes ~/ 60;
  return L10n.tr('ui-schedule.s49', {
    'hours': hours,
    'rest': minutes - hours * 60,
  });
}

/// `1234567` → `1.2m`；`12345` → `12.3k`；`999` → `999`。
String formatTokenCount(int n) {
  if (n < 1000) return '$n';
  if (n < 1000000) {
    final k = n / 1000;
    return '${k.toStringAsFixed(k < 100 ? 1 : 0)}k';
  }
  final m = n / 1000000;
  return '${m.toStringAsFixed(m < 100 ? 1 : 0)}m';
}

/// 缓存命中率：优先「读 / (读+未缓存输入)」，缺字段时退「读 / 输入」。
/// 返回 `0–100` 的整数百分比；拿不到分母返回 null。
int? cacheHitRateOf(Map<String, String> values) {
  int? read(String key) => int.tryParse(values[key] ?? '');
  final hit = read('cacheReadTokens');
  if (hit == null) return null;
  final uncached = read('uncachedInputTokens');
  final input = read('inputTokens');
  final total = (uncached != null && uncached > 0)
      ? hit + uncached
      : (input != null && input >= hit ? input : null);
  if (total == null || total <= 0) return null;
  return (hit * 100 / total).round().clamp(0, 100);
}

/// 上下文占用百分比：`pressureTokens / contextWindow`；缺字段返回 null。
int? contextPercentOf(Map<String, String> values) {
  final used = int.tryParse(values['pressureTokens'] ?? '');
  final window = int.tryParse(values['contextWindow'] ?? '');
  if (used == null || window == null || window <= 0) return null;
  return (used * 100 / window).round().clamp(0, 100);
}

/// 与上下文百分比重复的原始行；`decodeTokens` 通常等于 `outputTokens`。
/// 返回需要隐藏的键集合（由调用方在渲染时跳过）。
Set<String> redundantStatKeys(Map<String, String> values) {
  final hidden = <String>{};
  if (contextPercentOf(values) != null) hidden.add('pressureTokens');
  final out = values['outputTokens'];
  final dec = values['decodeTokens'];
  if (out != null && dec != null && out == dec) hidden.add('decodeTokens');
  final steps = values['steps'];
  final ttftSteps = values['ttftSteps'];
  if (steps != null && ttftSteps != null && steps == ttftSteps) {
    hidden.add('ttftSteps');
  }
  return hidden;
}

/// 在原始行序列上补派生行、去重复行（保持后端顺序）。
///
/// 派生行插在它依赖的那一行后面：命中率跟在「缓存读取」后，
/// 已用上下文跟在「上下文压力」后，读起来有因果。
List<MapEntry<String, String>> decorateStatRows(
  List<MapEntry<String, String>> rows,
) {
  final values = <String, String>{for (final r in rows) r.key: r.value};
  final hidden = redundantStatKeys(values);
  final hit = cacheHitRateOf(values);
  final percent = contextPercentOf(values);
  final out = <MapEntry<String, String>>[];
  for (final row in rows) {
    if (hidden.contains(row.key)) {
      // pressureTokens 被「已用上下文」替代：把它占的位子让给派生行。
      if (row.key == 'pressureTokens' && percent != null) {
        out.add(MapEntry('usedPercent', '$percent%'));
      }
      continue;
    }
    out.add(row);
    if (row.key == 'cacheReadTokens' && hit != null) {
      out.add(MapEntry('cacheHitRate', '$hit%'));
    }
  }
  return out;
}
