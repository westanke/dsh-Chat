/// 工具调用相关的模型与措辞表（从 models.dart 拆出，宪法 §7 单文件 ≤500 行）。
///
/// 措辞对齐官方（与 dsh-companion 的 ChatToolPresentation 同源）：内核的
/// `tool/call` 没有结构化 summary 字段（已逐条核实），只能按工具名与参数近似还原；
/// `run_code` 的 arguments 里会内嵌 `tools.bash` 等名字，扫一遍即可得到
/// 「运行了代码，执行了命令」这类组合。
library;

import 'dart:convert';

import '../design/l10n.dart';

/// 一次工具调用（`tool/call` + `tool/result` 按 callId 合并后的展示形态）。
class ToolCallInfo {
  const ToolCallInfo({
    required this.callId,
    required this.name,
    required this.phrases,
    this.summary,
    this.failed = false,
    this.durationMs,
    this.resultText,
    this.rawArguments,
    this.preparing = false,
    this.errorCode,
    this.meta,
  });

  final String callId;
  final String name;

  /// 动作短语，如 `['运行了代码', '执行了命令']`（措辞对齐官方）。
  final List<String> phrases;

  /// 参数摘要（description / path / command / query 的首行）。
  final String? summary;
  final bool failed;
  final int? durationMs;

  /// 执行结果正文（tool/result 的 text 段拼接；图片段一行占位）。
  /// 详情展开用，companion ChatToolPresentation 的 toolResultText 口径。
  final String? resultText;

  /// arguments 原串（JSON 字符串），详情展开用（models.dart 组装时带上）。
  final String? rawArguments;

  /// 参数流式生成中（官方 preparing 态，chat.message.delta kind='tool-call'；
  /// bridge fdb85da 起）。历史路径没有该标记，靠 [rawArguments]==null 近似。
  final bool preparing;

  /// 内核失败分类（chat.tool.result 的 error.code 透传；官方状态机只有
  /// 'interrupted'→已停止、ask 的 'ASK_CANCELLED'→已取消，其余进失败态）。
  final String? errorCode;

  /// `tool/result` 的 `data.meta`（桥原样透传，形状由工具自己定）：
  /// - edit / write：`{path, operation?, diffs:[{path, oldText, newText}]}`
  /// - read：`{path, offset, lines:[{number,text}], totalLines}`
  /// - bash：`{cwd}`；read_image：`{path}`。
  ///
  /// 本轮改动卡（ui/turn_changes.dart）优先读 `diffs` 里的真实新旧全文，
  /// 拿不到才退回 arguments。
  final Map<String, dynamic>? meta;

  /// 折叠行用的主短语（run_code 取第一个，其余就是唯一那个）。
  String get phrase => phrases.isEmpty ? name : phrases.first;
}

/// 工具名 → 动作短语（对齐官方措辞，与 dsh-companion ChatToolPresentation 同源）。
///
/// 内核的 `tool/call` 没有结构化 summary 字段（已逐条核实），只能按工具名与
/// 参数近似还原；`run_code` 的 arguments 里会内嵌 `tools.bash` 等名字，扫一遍即可
/// 得到「运行了代码，执行了命令」这类组合。
final List<(String, String)> innerToolActions = [
  ('tools.edit', L10n.tr('bridge-core.s204')),
  ('tools.write', L10n.tr('bridge-core.s205')),
  ('tools.read', L10n.tr('bridge-core.s206')),
  ('tools.bash', L10n.tr('bridge-core.s207')),
  ('tools.grep', L10n.tr('bridge-core.s208')),
  ('tools.glob', L10n.tr('bridge-core.s209')),
];

final Map<String, String> toolPhraseByName = {
  'bash': L10n.tr('bridge-core.s207'),
  'pwsh': L10n.tr('bridge-core.s207'),
  'read': L10n.tr('bridge-core.s206'),
  'read_image': L10n.tr('bridge-core.s210'),
  'write': L10n.tr('bridge-core.s205'),
  'edit': L10n.tr('bridge-core.s204'),
  'grep': L10n.tr('bridge-core.s208'),
  'glob': L10n.tr('bridge-core.s209'),
  'web_fetch': L10n.tr('bridge-core.s211'),
  'web_search': L10n.tr('bridge-core.s212'),
  'memory': L10n.tr('bridge-core.s213'),
  'job_output': L10n.tr('bridge-core.s214'),
  'job_kill': L10n.tr('bridge-core.s215'),
  'adb_ui': L10n.tr('bridge-core.s216'),
  'working_directory': L10n.tr('bridge-core.s217'),
  'todo_write': L10n.tr('bridge-core.s218'),
  'wait_agent': L10n.tr('bridge-core.s219'),
  'update_goal': L10n.tr('bridge-core.s220'),
  'compress': L10n.tr('bridge-core.s221'),
  'workflow': L10n.tr('bridge-core.s222'),
  'send_message': L10n.tr('bridge-core.s223'),
  'lead': L10n.tr('bridge-core.s224'),
  'skill': L10n.tr('bridge-core.s225'),
  'schedule_create': L10n.tr('bridge-core.s226'),
  'schedule_list': L10n.tr('bridge-core.s227'),
  'schedule_delete': L10n.tr('bridge-core.s228'),
  'schedule_update': L10n.tr('bridge-core.s229'),
  'team_task_create': L10n.tr('bridge-core.s230'),
  'team_task_list': L10n.tr('bridge-core.s231'),
  'team_task_get': L10n.tr('bridge-core.s232'),
  'team_task_update': L10n.tr('bridge-core.s233'),
  'subagent': L10n.tr('bridge-core.s234'),
  'ask_user_question': L10n.tr('bridge-core.s235'),
};

List<String> toolPhrases(String name, String? arguments) {
  final raw = arguments ?? '';
  if (name == 'run_code') {
    final out = <String>[L10n.tr('bridge-core.s236')];
    for (final (needle, phrase) in innerToolActions) {
      if (raw.contains(needle) && !out.contains(phrase)) out.add(phrase);
    }
    return out;
  }
  final byName = toolPhraseByName[name];
  if (byName != null) return [byName];
  if (name.startsWith('mcp__')) {
    return [
      L10n.tr('bridge-core.s237', {
        'name': name.substring(5).replaceAll('__', ' · '),
      }),
    ];
  }
  return [name.isEmpty ? L10n.tr('bridge-core.s238') : name];
}

/// 从 arguments JSON 里挑一个最能说明「在干什么」的字段首行。
String? toolSummary(String? arguments) {
  if (arguments == null || arguments.trim().isEmpty) return null;
  try {
    final parsed = jsonDecode(arguments);
    if (parsed is Map) {
      for (final key in const [
        'description',
        'path',
        'file_path',
        'query',
        'pattern',
        'url',
        'command',
        'name',
        'package',
      ]) {
        final v = parsed[key];
        if (v is String && v.trim().isNotEmpty) {
          return v.split('\n').first;
        }
      }
    }
  } on FormatException {
    return null;
  }
  return null;
}

/// 从 tool/result 的 content 数组提取正文（companion toolResultText 口径）：
/// text 段直接拼接，image 段一行占位（字节在服务端附件存储，拿不到）。
String? toolResultText(dynamic content) {
  if (content is String) {
    final s = content.trim();
    return s.isEmpty ? null : s;
  }
  if (content is! List) return null;
  final buf = StringBuffer();
  var hasImage = false;
  for (final block in content) {
    if (block is! Map) continue;
    final type = (block['type'] ?? '') as String;
    if (type == 'image') {
      hasImage = true;
    } else if (block['text'] is String) {
      final t = (block['text'] as String).trim();
      if (t.isNotEmpty) {
        if (buf.isNotEmpty) buf.writeln();
        buf.write(t);
      }
    }
  }
  var out = buf.toString().trim();
  if (out.isEmpty && hasImage) out = L10n.tr('bridge-core.s239');
  return out.isEmpty ? null : out;
}

/// 解析中的工具调用（result 还没到）。
class RawToolCall {
  RawToolCall({
    required this.callId,
    required this.name,
    required this.arguments,
    required this.time,
    this.resultText,
    this.failed = false,
    this.meta,
  });

  final String callId;
  final String name;
  final String? arguments;
  final int time;

  /// tool/result 的正文（text 段拼接 + 图片一行占位），到达时补上。
  String? resultText;
  bool failed;

  /// tool/result 的 `data.meta`（见 [ToolCallInfo.meta]）。
  Map<String, dynamic>? meta;

  ToolCallInfo toInfo() => ToolCallInfo(
    callId: callId,
    name: name,
    phrases: toolPhrases(name, arguments),
    summary: toolSummary(arguments),
    failed: failed,
    resultText: resultText,
    rawArguments: arguments,
    meta: meta,
  );
}

/// 从 assistant content 数组里抽出内嵌的 tool-call 块。
List<RawToolCall> extractToolCalls(dynamic content) {
  final out = <RawToolCall>[];
  if (content is! List) return out;
  for (final block in content) {
    if (block is! Map) continue;
    if (block['type'] != 'tool-call') continue;
    final id = (block['id'] ?? '') as String;
    if (id.isEmpty) continue;
    out.add(
      RawToolCall(
        callId: id,
        name: (block['name'] ?? '') as String,
        arguments: block['arguments'] as String?,
        time: 0,
      ),
    );
  }
  return out;
}
