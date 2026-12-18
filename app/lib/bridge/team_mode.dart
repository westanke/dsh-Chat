/// 「智能体团队动作」会话开关的帧封装（team_frames.dart 的 part）。
///
/// 协议事实来源：`dsh-remote-bridge/src/host/ws-team.ts` 的 `team-mode-set` 帧
/// （2026-12-18 加，能力位 `team-mode-v1`）：
/// - 客户端 `{type:'team-mode-set', sessionId, enabled, requestId?}`；
/// - 桥同名回帧 `{kind:'team-mode-set', data:{sessionId, enabled, requestId?}}`；
/// - 桥以 owner peer 身份经 typert Remote `agentTeams/setEnabled` 落到内核
///   （内核是会话级开关 `teamMode.enabled`，见内核 dsh-agent-team 投影）。
///
/// 之所以单独成 part 而不是塞进 team_frames.dart：后者已满 500 行（宪法 §7）。
part of 'team_frames.dart';

/// 团队动作开关写帧名（`ws-team.ts` 的 `team-mode-set`）。
const String teamModeSetFrame = 'team-mode-set';

extension GatewayTeamFrames on GatewayClient {
  /// 本桥是否支持 `agent-team`（`hello.frames`；老桥无字段即 false）。
  bool get supportsAgentTeam => hasFrame(agentTeamFrame);

  /// 本桥是否支持 `subagents`。
  bool get supportsSubagents => hasFrame(subagentsFrame);

  /// 本桥是否支持会话级「智能体团队动作」开关（`team-mode-set` 帧）。
  ///
  /// 双检：帧在词表里 + 能力位 `team-mode-v1` 在场。桥在内核没装
  /// dsh-agent-team 时不发该位（写下去只会回 unavailable），所以无位就隐藏
  /// 入口，与「功能不存在」区分开。与 [supportsAgentTeam] 分开：读投影的老桥
  /// 也能有团队页，但写开关要新帧。
  bool get supportsTeamMode =>
      hasFrame(teamModeSetFrame) && hasCapability(DsCapabilities.teamMode);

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

  /// 切换会话级「智能体团队动作」开关（`team-mode-set` 帧）。
  ///
  /// 返回桥回显的 [enabled]（以服务端为准，客户端不本地假成功）：桥回帧带
  /// `enabled` 就采信它；缺席时退回请求值（兼容回帧暂不带该字段的老桥）。
  Future<bool> teamModeSet(String sessionId, bool enabled) async {
    if (!hasFrame(teamModeSetFrame)) {
      throw RequestException('NOT_SUPPORTED', L10n.tr('bridge-feat.s214'));
    }
    if (sessionId.trim().isEmpty) {
      throw RequestException('MISSING_PARAMS', L10n.tr('bridge-feat.s215'));
    }
    try {
      final data = await request(teamModeSetFrame, {
        'sessionId': sessionId,
        'enabled': enabled,
      });
      final replied = data['enabled'];
      return replied is bool ? replied : enabled;
    } on RequestException catch (error) {
      throw teamFrameError(error);
    }
  }
}
