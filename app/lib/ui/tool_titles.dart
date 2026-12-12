/// 官方工具行标题三段分派（task-5 对齐 dsh-client-ui-tool 0.2.2-rc.1）。
///
/// 官方 `toolTitleKey(toolName)`：
/// 1. TOOL_TITLE_KEYS 精确名表（含 SEARCH/WEB/LSP 组件覆盖，合并进本表）；
/// 2. 否则 `VARIANT_TITLE_KEYS[classifyTool(name)]`（bash/read/search/write/
///    edit/code 六变体；其余落 tool.title.generic）。
/// zh 词值取自官方合并词表（/tmp/official_zh.json，679 key）。
///
/// 偏差记录：官方 lsp 行标题按结果 kind 二段分派（查找定义/查找引用/…），
/// 我们在折叠行拿不到结果结构，统一用 tool.title.lsp（查询代码符号）。
library;

import '../design/l10n.dart';

/// 官方 TOOL_VARIANTS（tool bundle:111）——精确名 → 变体；未命中 → others。
enum ToolVariant { bash, read, search, write, edit, code, others }

ToolVariant classifyTool(String bareName) => switch (bareName) {
  'bash' || 'pwsh' => ToolVariant.bash,
  'read' ||
  'read_image' ||
  'web_fetch' ||
  'cordis_package_inspect' ||
  'cordis_runtime_inspect' => ToolVariant.read,
  'web_search' || 'grep' || 'glob' => ToolVariant.search,
  'write' => ToolVariant.write,
  'edit' || 'apply_patch' => ToolVariant.edit,
  'run_code' => ToolVariant.code,
  _ => ToolVariant.others,
};

/// TOOL_TITLE_KEYS + SEARCH_TITLE_KEYS + WEB_TITLE_KEYS（zh 值）。
const Map<String, String> _toolTitles = {
  // 过程组里的推理段（bridge 用伪工具名 `thinking` 插入，见 history_page）。
  'thinking': 'chatrender.s81',
  'apply_patch': 'chatrender.s82',
  'cordis_package_inspect': 'chatrender.s83',
  'cordis_runtime_inspect': 'chatrender.s83',
  'cordis_run': 'chatrender.s84',
  'cordis_stop': 'chatrender.s85',
  'cordis_undefine': 'chatrender.s86',
  'pwsh': 'chatrender.s87',
  'read_image': 'chatrender.s88',
  'todo_write': 'chatrender.s89',
  'ask_user_question': 'chatrender.s90',
  'create_goal': 'chatrender.s91',
  'get_goal': 'chatrender.s92',
  'update_goal': 'chatrender.s93',
  'schedule_create': 'chatrender.s94',
  'schedule_list': 'chatrender.s95',
  'schedule_view': 'chatrender.s96',
  'schedule_edit': 'chatrender.s97',
  'schedule_delete': 'chatrender.s98',
  'schedule_update': 'chatrender.s99',
  'cordis_inspect_list': 'chatrender.s100',
  'cordis_inspect_query': 'chatrender.s101',
  'cordis_inspect_self': 'chatrender.s102',
  'workflow': 'chatrender.s103',
  'ralph': 'chatrender.s104',
  // 内核 `@deepseek-ai/dsh-experimental-tool-worktree` 的唯一工具（issue #8）。
  // 刻意**不**并进 classifyTool 的变体：变体决定图标与摘要形态，工作树不属于
  // bash/read/search/write/edit/code 任何一类，保持 others 才不会误导。
  'create_worktree': 'chatrender.s105',
  'session_event_read': 'chatrender.s106',
  'session_event_search': 'chatrender.s107',
  'session_event_trace': 'chatrender.s108',
  'session_search': 'chatrender.s109',
  'session_trace': 'chatrender.s110',
  'list_subagent_models': 'chatrender.s111',
  'subagent': 'chatrender.s112',
  'list_agents': 'chatrender.s113',
  'send_message': 'chatrender.s114',
  'interrupt_agent': 'chatrender.s115',
  'job_list': 'chatrender.s116',
  'job_output': 'chatrender.s117',
  'job_kill': 'chatrender.s118',
  'terminal_open': 'chatrender.s119',
  'terminal_read': 'chatrender.s120',
  'terminal_list': 'chatrender.s121',
  'terminal_signal': 'chatrender.s122',
  'terminal_close': 'chatrender.s123',
  'lsp': 'chatrender.s124',
  'spawn_teammate': 'chatrender.s125',
  'team_task_create': 'chatrender.s126',
  'team_task_get': 'chatrender.s127',
  'team_task_update': 'chatrender.s128',
  'team_task_list': 'chatrender.s129',
  'wait_agent': 'chatrender.s130',
  'grep': 'chatrender.s131',
  'glob': 'chatrender.s132',
  'web_search': 'chatrender.s133',
  'web_fetch': 'chatrender.s134',
};

/// VARIANT_TITLE_KEYS（zh 值）；others → tool.title.generic。
const Map<ToolVariant, String> _variantTitles = {
  ToolVariant.bash: 'chatrender.s87',
  ToolVariant.read: 'chatrender.s135',
  ToolVariant.search: 'chatrender.s136',
  ToolVariant.write: 'chatrender.s137',
  ToolVariant.edit: 'chatrender.s138',
  ToolVariant.code: 'chatrender.s139',
  ToolVariant.others: 'chatrender.s140',
};

/// 剥 `tools.` 前缀后的裸名。
String bareToolName(String toolName) =>
    toolName.startsWith('tools.') ? toolName.substring(6) : toolName;

/// 工具行标题（官方 toolTitleKey → zh）。
String toolTitle(String toolName) {
  final bare = bareToolName(toolName);
  return L10n.tr(_toolTitles[bare] ?? _variantTitles[classifyTool(bare)]!);
}

/// tool.title.generic 工具：官方摘要带原工具名前缀（`工具调用 · <name>`）。
bool isGenericTool(String toolName) {
  final bare = bareToolName(toolName);
  return !_toolTitles.containsKey(bare) &&
      classifyTool(bare) == ToolVariant.others;
}
