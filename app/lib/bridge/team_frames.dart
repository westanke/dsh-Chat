/// 智能体团队 / 子会话目录（`agent-team` / `subagents`）的客户端模型与帧封装。
///
/// 协议事实来源（dsh-remote-bridge，2026-12-03 HEAD）：
/// - `src/host/ws-team.ts:33-88`：两个帧都只读会话投影基线
///   （`sessionController.projections` 的 `values.agentTeam` / `values.subagentCatalog`）。
/// - `src/host/ws-team.ts:49`：帧名决定读哪个投影键。
/// - `src/host/ws-team.ts:55-58`：`migration-required` **只回状态**，不带投影键。
/// - `src/host/ws-team.ts:70-79`：`ready` 回传投影键；`unavailable` 时键为 null；
///   `asOfSeq` 只在桥拿得到时出现。
/// - `src/host/ws-team.ts:135-140`：`agentTeam` 须 `{members:[], tasks:[]}`，
///   `subagentCatalog` 须为数组；形状不对由桥回 `BAD_PROJECTION`（502）。
/// - `src/host/ws-protocol.ts:325`（客户端帧集合）与 `:400-401`（应答 kind，与请求同名；无独立能力位）。
/// - `docs/project/API.md:1203`：`sessionId`, `requestId?`，回
///   `projectionState:'ready'|'unavailable'|'migration-required'`。
///
/// 成员/任务字段沿用内核投影，与 `app/lib/bridge/projections.dart:200-252`
/// 及 dsh-companion `data/AgentTeamProjection.kt:37-71` 同源；模型保留未知键
/// （[raw]），桥以后加字段不会解析失败。
library;

import '../design/l10n.dart';
import 'gateway.dart';

/// 团队投影帧名（`src/host/ws-team.ts:4-5`）。
const String agentTeamFrame = 'agent-team';

/// 子会话目录帧名（`src/host/ws-team.ts:4-5`）。
const String subagentsFrame = 'subagents';

String _str(Map<String, dynamic> json, String key, [String fallback = '']) {
  final value = json[key];
  return value is String ? value : fallback;
}

String? _strOrNull(Object? raw) => raw is String && raw.isNotEmpty ? raw : null;

int? _intOf(Object? raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  return null;
}

List<Map<String, dynamic>> _objectArray(Object? raw) {
  if (raw is! List) return const <Map<String, dynamic>>[];
  return <Map<String, dynamic>>[
    for (final item in raw)
      if (item is Map) Map<String, dynamic>.from(item),
  ];
}

List<String> _stringList(Object? raw) {
  if (raw is! List) return const <String>[];
  return <String>[
    for (final item in raw)
      if (item is String) item,
  ];
}

/// 会话投影的三态（`src/host/ws-team.ts:12-15`）。
///
/// `projectionState != ready` 时正文可以完全没有 payload：UI 必须据 [state]
/// 显示「不可用 / 需要迁移」，不能把缺席当成「空团队」。
enum TeamProjectionState {
  ready('ready', 'bridge-feat.s164'),
  unavailable('unavailable', 'bridge-feat.s165'),
  migrationRequired('migration-required', 'bridge-feat.s166'),

  /// 防御口：桥以后新增状态时不抛异常，UI 按「状态未知」提示。
  unknown('unknown', 'bridge-feat.s167');

  const TeamProjectionState(this.wire, this._labelKey);

  /// 协议线值。
  final String wire;
  final String _labelKey;

  String get label => L10n.tr(_labelKey);

  static TeamProjectionState fromWire(Object? raw) {
    final value = raw is String ? raw : '';
    for (final state in TeamProjectionState.values) {
      if (state.wire == value) return state;
    }
    return TeamProjectionState.unknown;
  }
}

/// 团队成员一行（官方 `TeamMemberView`，`ws-team.ts:49` 的 `agentTeam.members[]`）。
class AgentTeamMember {
  const AgentTeamMember({
    required this.id,
    required this.name,
    required this.role,
    required this.phase,
    this.error,
    this.raw = const <String, dynamic>{},
  });

  factory AgentTeamMember.fromJson(Map<String, dynamic> json) {
    final id = _str(json, 'id');
    return AgentTeamMember(
      id: id,
      name: _str(json, 'name', id),
      role: _str(json, 'role', 'teammate'),
      phase: _str(json, 'phase', 'active'),
      error: _strOrNull(json['error']),
      raw: Map<String, dynamic>.from(json),
    );
  }

  /// 成员 id（内核里就是该成员的 SessionId）。
  final String id;

  /// 展示名；桥缺席时退回 [id]。
  final String name;

  /// 角色线值：`lead` / `teammate`（未知值原样保留）。
  final String role;

  /// 阶段线值：`active` / `failed` 等（未知值原样保留）。
  final String phase;

  /// 失败原因；正常成员没有这个键。
  final String? error;

  /// 解析时的原始对象：保留未知字段，序列化不丢信息。
  final Map<String, dynamic> raw;

  bool get isLead => role == 'lead';
  bool get isFailed =>
      phase == 'failed' || (error != null && error!.isNotEmpty);

  /// 显式序列化（宪法 §7）。
  Map<String, dynamic> toJson() => <String, dynamic>{
    ...raw,
    'id': id,
    'name': name,
    'role': role,
    'phase': phase,
    if (error != null) 'error': error,
  };
}

/// 共享任务板一行（官方 `TeamTaskView`，`ws-team.ts:49` 的 `agentTeam.tasks[]`）。
///
/// [ownerName] 是服务端按名册 join 出来的人名，投影里没有 ownerId。
class AgentTeamTask {
  const AgentTeamTask({
    required this.id,
    required this.subject,
    required this.description,
    required this.status,
    this.blockedBy = const <String>[],
    this.writeScopes = const <String>[],
    this.ownerName,
    this.ready = true,
    this.raw = const <String, dynamic>{},
  });

  factory AgentTeamTask.fromJson(Map<String, dynamic> json) => AgentTeamTask(
    id: _str(json, 'id'),
    subject: _str(json, 'subject'),
    description: _str(json, 'description'),
    status: _str(json, 'status', 'pending'),
    blockedBy: _stringList(json['blockedBy']),
    writeScopes: _stringList(json['writeScopes']),
    ownerName: _strOrNull(json['ownerName']),
    ready: json['ready'] is bool ? json['ready'] as bool : true,
    raw: Map<String, dynamic>.from(json),
  );

  final String id;
  final String subject;
  final String description;

  /// 状态线值：`pending` / `in_progress` / `completed` 等。
  final String status;

  /// 前置任务 id：都完成前 [ready] 通常为 false。
  final List<String> blockedBy;

  /// 允许写入的路径/范围声明。
  final List<String> writeScopes;

  /// 负责人展示名；未指派时没有这个键。
  final String? ownerName;

  /// 当前能不能领（false 通常是前置未完成）。
  final bool ready;

  /// 解析时的原始对象（未知字段原样保留）。
  final Map<String, dynamic> raw;

  bool get isCompleted => status == 'completed';
  bool get isActive => status == 'pending' || status == 'in_progress';

  Map<String, dynamic> toJson() => <String, dynamic>{
    ...raw,
    'id': id,
    'subject': subject,
    'description': description,
    'status': status,
    'blockedBy': blockedBy,
    'writeScopes': writeScopes,
    if (ownerName != null) 'ownerName': ownerName,
    'ready': ready,
  };
}

/// 子会话目录一行（官方 `SubagentCatalogEntry`，`ws-team.ts:49` 的
/// `values.subagentCatalog[]`）。
class SubagentCatalogEntry {
  const SubagentCatalogEntry({
    required this.id,
    this.mode,
    this.label,
    this.createdAt,
    this.raw = const <String, dynamic>{},
  });

  factory SubagentCatalogEntry.fromJson(Map<String, dynamic> json) =>
      SubagentCatalogEntry(
        // 兼容官方 `id` 与老夹具的 `sessionId`，优先 id。
        id: _str(json, 'id', _str(json, 'sessionId')),
        mode: _strOrNull(json['mode']),
        label: _strOrNull(json['label']),
        createdAt: _intOf(json['createdAt']),
        raw: Map<String, dynamic>.from(json),
      );

  final String id;

  /// 子会话模式：`continuable` / `one-shot` / `external` 等（未知值原样保留）。
  final String? mode;

  /// 展示名；缺席时 UI 用 [id] 前缀。
  final String? label;

  /// 创建时刻（epoch ms）。
  final int? createdAt;

  /// 解析时的原始对象（未知字段原样保留）。
  final Map<String, dynamic> raw;

  Map<String, dynamic> toJson() => <String, dynamic>{
    ...raw,
    'id': id,
    if (mode != null) 'mode': mode,
    if (label != null) 'label': label,
    if (createdAt != null) 'createdAt': createdAt,
  };
}

/// 投影状态的人话说明；[hasPayload] 区分「状态说 ready 但正文没给」的畸形应答。
String teamProjectionNote(
  TeamProjectionState state, {
  required bool hasPayload,
}) => switch (state) {
  TeamProjectionState.ready => hasPayload ? '' : L10n.tr('bridge-feat.s168'),
  TeamProjectionState.unavailable => L10n.tr('bridge-feat.s169'),
  TeamProjectionState.migrationRequired => L10n.tr('bridge-feat.s170'),
  TeamProjectionState.unknown => L10n.tr('bridge-feat.s171'),
};

/// `agent-team` 应答的客户端模型（`ws-team.ts:70-79`）。
///
/// 构造来源只有 [fromJson]（应答整包）；`hasTeamPayload == false` 表示桥
/// 没给 `agentTeam` 键（unavailable / migration-required），此时
/// [members] 与 [tasks] 必然是空表，但**不能**据此说团队为空。
class AgentTeamView {
  const AgentTeamView({
    required this.sessionId,
    required this.state,
    this.requestId,
    this.asOfSeq,
    this.failure,
    this.members = const <AgentTeamMember>[],
    this.tasks = const <AgentTeamTask>[],
    this.hasTeamPayload = false,
  });

  factory AgentTeamView.fromJson(Map<String, dynamic> json) {
    final rawTeam = json['agentTeam'];
    final team = rawTeam is Map
        ? Map<String, dynamic>.from(rawTeam)
        : const <String, dynamic>{};
    return AgentTeamView(
      sessionId: _str(json, 'sessionId'),
      requestId: _strOrNull(json['requestId']),
      state: TeamProjectionState.fromWire(json['projectionState']),
      asOfSeq: _intOf(json['asOfSeq']),
      failure: _strOrNull(team['failure']),
      members: <AgentTeamMember>[
        for (final m in _objectArray(team['members']))
          AgentTeamMember.fromJson(m),
      ],
      tasks: <AgentTeamTask>[
        for (final t in _objectArray(team['tasks'])) AgentTeamTask.fromJson(t),
      ],
      hasTeamPayload: rawTeam is Map,
    );
  }

  final String sessionId;

  /// 请求回显的 requestId（桥只在请求带了才回）。
  final String? requestId;

  final TeamProjectionState state;

  /// 投影基线的事件序号；桥拿不到时缺席。
  final int? asOfSeq;

  /// `agentTeam.failure`：内核投影自带的错误文案（正常时没有这个键）。
  final String? failure;

  final List<AgentTeamMember> members;
  final List<AgentTeamTask> tasks;

  /// 应答里 `agentTeam` 是不是一个对象（false = 键缺席或为 null）。
  final bool hasTeamPayload;

  /// 团队是否可以展示：状态 ready **且**正文真的给了。
  bool get isReady => state == TeamProjectionState.ready && hasTeamPayload;

  /// 是否处于「不可用」态（UI 显示提示而不是空名单）。
  ///
  /// 含 `ready` 但正文缺席的畸形应答；`migration-required` 单独走
  /// [isMigrationRequired]，不算不可用。
  bool get isUnavailable => !isReady && !isMigrationRequired;

  bool get isMigrationRequired =>
      state == TeamProjectionState.migrationRequired;

  /// 有没有成员（只有 [isReady] 时才有意义）。
  bool get hasTeam => members.isNotEmpty;

  int get leadCount => members.where((m) => m.isLead).length;

  int get teammateCount => members.where((m) => !m.isLead).length;

  int get activeTaskCount => tasks.where((t) => t.isActive).length;

  int get completedTaskCount => tasks.where((t) => t.isCompleted).length;

  /// 提示条文案：可用时为空串。
  String get stateNote => teamProjectionNote(state, hasPayload: hasTeamPayload);

  /// 显式序列化；`migration-required` 不带投影键，与桥一致。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'sessionId': sessionId,
    if (requestId != null) 'requestId': requestId,
    'projectionState': state.wire,
    if (asOfSeq != null) 'asOfSeq': asOfSeq,
    if (state == TeamProjectionState.ready && hasTeamPayload)
      'agentTeam': <String, dynamic>{
        if (failure != null) 'failure': failure,
        'members': <Map<String, dynamic>>[for (final m in members) m.toJson()],
        'tasks': <Map<String, dynamic>>[for (final t in tasks) t.toJson()],
      },
    if (state == TeamProjectionState.unavailable) 'agentTeam': null,
  };
}

/// `subagents` 应答的客户端模型（`ws-team.ts:70-79`）。
class SubagentCatalogView {
  const SubagentCatalogView({
    required this.sessionId,
    required this.state,
    this.requestId,
    this.asOfSeq,
    this.entries = const <SubagentCatalogEntry>[],
    this.hasCatalogPayload = false,
  });

  factory SubagentCatalogView.fromJson(Map<String, dynamic> json) {
    final rawCatalog = json['subagentCatalog'];
    return SubagentCatalogView(
      sessionId: _str(json, 'sessionId'),
      requestId: _strOrNull(json['requestId']),
      state: TeamProjectionState.fromWire(json['projectionState']),
      asOfSeq: _intOf(json['asOfSeq']),
      entries: <SubagentCatalogEntry>[
        for (final e in _objectArray(rawCatalog))
          SubagentCatalogEntry.fromJson(e),
      ],
      hasCatalogPayload: rawCatalog is List,
    );
  }

  final String sessionId;

  /// 请求回显的 requestId（桥只在请求带了才回）。
  final String? requestId;

  final TeamProjectionState state;

  final int? asOfSeq;

  /// 子会话目录；`unavailable` 时为空表。
  final List<SubagentCatalogEntry> entries;

  /// 应答里 `subagentCatalog` 是不是数组（false = 键缺席或为 null）。
  final bool hasCatalogPayload;

  bool get isReady => state == TeamProjectionState.ready && hasCatalogPayload;

  /// 同 [AgentTeamView.isUnavailable]：非 ready 且非迁移态都按不可用提示。
  bool get isUnavailable => !isReady && !isMigrationRequired;

  bool get isMigrationRequired =>
      state == TeamProjectionState.migrationRequired;

  /// 提示条文案：可用时为空串。
  String get stateNote =>
      teamProjectionNote(state, hasPayload: hasCatalogPayload);

  Map<String, dynamic> toJson() => <String, dynamic>{
    'sessionId': sessionId,
    if (requestId != null) 'requestId': requestId,
    'projectionState': state.wire,
    if (asOfSeq != null) 'asOfSeq': asOfSeq,
    if (state == TeamProjectionState.ready && hasCatalogPayload)
      'subagentCatalog': <Map<String, dynamic>>[
        for (final e in entries) e.toJson(),
      ],
    if (state == TeamProjectionState.unavailable) 'subagentCatalog': null,
  };
}

/// 团队帧的错误 → 用户能照着做的一句中文。
///
/// `MISSING_PARAMS` 与 `BAD_PROJECTION` 的语义见 `ws-team.ts:41-47/61-68`。
RequestException teamFrameError(RequestException error) {
  final text = switch (error.code) {
    'MISSING_PARAMS' => L10n.tr('bridge-feat.s172'),
    'BAD_PROJECTION' => L10n.tr('bridge-feat.s173'),
    'FORBIDDEN_SCOPE' => L10n.tr('bridge-feat.s174'),
    'SESSION_NOT_FOUND' => L10n.tr('bridge-feat.s123'),
    'INTERNAL_ERROR' => L10n.tr('bridge-feat.s175'),
    'NOT_SUPPORTED' => L10n.tr('bridge-feat.s176'),
    'TIMEOUT' => L10n.tr('bridge-feat.s177'),
    'NOT_CONNECTED' => L10n.tr('bridge-feat.s126'),
    _ =>
      error.message.isEmpty
          ? L10n.tr('bridge-feat.s178', {'code': error.code})
          : error.message,
  };
  return RequestException(
    error.code,
    text,
    retryable: error.retryable,
    statusCode: error.statusCode,
    details: error.details,
  );
}

extension GatewayTeamFrames on GatewayClient {
  /// 本桥是否支持 `agent-team`（`hello.frames`；老桥无字段即 false）。
  bool get supportsAgentTeam => hasFrame(agentTeamFrame);

  /// 本桥是否支持 `subagents`。
  bool get supportsSubagents => hasFrame(subagentsFrame);

  /// 读团队投影（`agent-team` 帧）。
  ///
  /// 返回模型始终可构造：`unavailable` / `migration-required` 时
  /// [AgentTeamView.isReady] 为 false、[AgentTeamView.stateNote] 给出原因，
  /// 调用方不要拿空 [AgentTeamView.members] 当「团队没人」。
  Future<AgentTeamView> agentTeam(String sessionId) async {
    if (!hasFrame(agentTeamFrame)) {
      throw RequestException('NOT_SUPPORTED', L10n.tr('bridge-feat.s179'));
    }
    if (sessionId.trim().isEmpty) {
      throw RequestException('MISSING_PARAMS', L10n.tr('bridge-feat.s180'));
    }
    try {
      final data = await request(agentTeamFrame, {'sessionId': sessionId});
      return AgentTeamView.fromJson(data);
    } on RequestException catch (error) {
      throw teamFrameError(error);
    }
  }

  /// 读子会话目录（`subagents` 帧）。
  Future<SubagentCatalogView> subagentCatalog(String sessionId) async {
    if (!hasFrame(subagentsFrame)) {
      throw RequestException('NOT_SUPPORTED', L10n.tr('bridge-feat.s181'));
    }
    if (sessionId.trim().isEmpty) {
      throw RequestException('MISSING_PARAMS', L10n.tr('bridge-feat.s182'));
    }
    try {
      final data = await request(subagentsFrame, {'sessionId': sessionId});
      return SubagentCatalogView.fromJson(data);
    } on RequestException catch (error) {
      throw teamFrameError(error);
    }
  }
}
