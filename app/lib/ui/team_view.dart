/// 团队面板：`agent-team` 独立帧的展示层（成员 / 共享任务 / 三态空态）。
/// 与「智能团队」投影不同，这里能表达 `migration-required` / `unavailable`
/// ——两者没有投影正文，绝不能渲染成「空团队」，必须各给一句人话 + 重试。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/gateway.dart';
import '../bridge/team_frames.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'window_class.dart';

/// 团队面板整页（顶栏菜单 / 二级页 push 用）。
class TeamViewPage extends StatelessWidget {
  const TeamViewPage({
    super.key,
    required this.gateway,
    required this.sessionId,
    required this.colors,
  });

  final GatewayClient gateway;
  final String sessionId;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Scaffold(
      backgroundColor: c.bgBase,
      appBar: AppBar(
        backgroundColor: c.bgLayer1,
        foregroundColor: c.labelPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          L10n.tr('ui-plugins.s26'),
          style: DsTypography.pageTitle.copyWith(color: c.labelPrimary),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: readableColumnWidth(MediaQuery.sizeOf(context).width),
            ),
            child: TeamViewBody(
              gateway: gateway,
              sessionId: sessionId,
              colors: c,
            ),
          ),
        ),
      ),
    );
  }
}

/// 打开团队面板（独立二级页）。
Future<void> showTeamView(
  BuildContext context, {
  required GatewayClient gateway,
  required String sessionId,
  required DsColors colors,
}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          TeamViewPage(gateway: gateway, sessionId: sessionId, colors: colors),
    ),
  );
}

/// 可嵌入的团队面板主体：自己拉 `agent-team` 帧，管加载 / 错误 / 三态。
class TeamViewBody extends StatefulWidget {
  const TeamViewBody({
    super.key,
    required this.gateway,
    required this.sessionId,
    required this.colors,
  });

  final GatewayClient gateway;
  final String sessionId;
  final DsColors colors;

  @override
  State<TeamViewBody> createState() => _TeamViewBodyState();
}

class _TeamViewBodyState extends State<TeamViewBody> {
  AgentTeamView? _view;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final view = await widget.gateway.agentTeam(widget.sessionId);
      if (!mounted) return;
      setState(() {
        _view = view;
        _loading = false;
      });
    } on RequestException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _error = L10n.tr('ui-plugins.s27', {'error': error});
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    final error = _error;
    if (error != null) {
      return ListView(
        padding: const EdgeInsets.all(DsSpacing.blockGap),
        children: [
          _EmptyPanel(
            colors: c,
            icon: Icons.error_outline,
            title: L10n.tr('ui-plugins.s28'),
            note: error,
            onRetry: _load,
          ),
        ],
      );
    }
    final view = _view;
    if (view == null) {
      return ListView(
        padding: const EdgeInsets.all(DsSpacing.blockGap),
        children: [
          _EmptyPanel(
            colors: c,
            icon: Icons.groups_outlined,
            title: L10n.tr('ui-plugins.s29'),
            note: L10n.tr('ui-plugins.s30'),
            onRetry: _load,
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        DsSpacing.screenPad,
        DsSpacing.blockGap,
        DsSpacing.screenPad,
        DsSpacing.blockGap,
      ),
      children: [
        _stateNote(c, view),
        const SizedBox(height: DsSpacing.blockGap),
        if (!view.isReady)
          _emptyForState(c, view)
        else if (view.members.isEmpty && view.tasks.isEmpty)
          _EmptyPanel(
            colors: c,
            icon: Icons.groups_outlined,
            title: L10n.tr('ui-plugins.s31'),
            note: L10n.tr('ui-plugins.s32'),
            onRetry: _load,
          )
        else
          ..._content(c, view),
      ],
    );
  }

  /// 顶部状态说明：`teamProjectionNote` 的空串表示可用，换成正面提示。
  Widget _stateNote(DsColors c, AgentTeamView view) {
    final ready = view.isReady;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsCardPadH,
        vertical: DsSpacing.activityStripPadV,
      ),
      decoration: BoxDecoration(
        color: ready ? c.settingsSurface : c.settingsWarnBg,
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      ),
      child: Row(
        children: [
          Icon(
            ready ? Icons.groups_outlined : Icons.info_outline,
            size: DsSpacing.actionIconSize,
            color: ready ? c.brand : c.chatStatusWarn,
          ),
          const SizedBox(width: DsSpacing.actionIconGap),
          Expanded(
            child: Text(
              ready ? L10n.tr('ui-plugins.s33') : view.stateNote,
              style: DsTypography.small.copyWith(
                color: ready ? c.labelSecondary : c.settingsWarnFg,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 三种「不能当空团队」的状态：各自标题 + 说明 + 重试。
  Widget _emptyForState(DsColors c, AgentTeamView view) {
    final (title, hint) = switch (view.state) {
      TeamProjectionState.migrationRequired => (
        L10n.tr('ui-plugins.s34'),
        L10n.tr('ui-plugins.s35'),
      ),
      TeamProjectionState.unavailable => (
        L10n.tr('ui-plugins.s36'),
        L10n.tr('ui-plugins.s37'),
      ),
      TeamProjectionState.ready => (
        L10n.tr('ui-plugins.s36'),
        L10n.tr('ui-plugins.s38'),
      ),
      TeamProjectionState.unknown => (
        L10n.tr('ui-plugins.s29'),
        L10n.tr('ui-plugins.s39'),
      ),
    };
    return _EmptyPanel(
      colors: c,
      icon: Icons.groups_outlined,
      title: title,
      note: hint,
      onRetry: _load,
    );
  }

  List<Widget> _content(DsColors c, AgentTeamView view) {
    final titles = <String, String>{
      for (final task in view.tasks)
        task.id: task.subject.isEmpty ? task.id : task.subject,
    };
    final failure = view.failure;
    return [
      if (failure != null && failure.isNotEmpty) ...[
        Text(failure, style: DsTypography.small.copyWith(color: c.danger)),
        const SizedBox(height: DsSpacing.liGap),
      ],
      _sectionTitle(
        c,
        L10n.tr('ui-plugins.s40', {'count': view.members.length}),
      ),
      if (view.members.isEmpty)
        _muted(c, L10n.tr('ui-plugins.s41'))
      else
        for (final member in view.members) _memberRow(c, member),
      const SizedBox(height: DsSpacing.blockGap),
      _sectionTitle(
        c,
        L10n.tr('ui-plugins.s42', {
          'done': view.completedTaskCount,
          'total': view.tasks.length,
        }),
      ),
      if (view.tasks.isEmpty)
        _muted(c, L10n.tr('ui-plugins.s43'))
      else
        for (final task in view.tasks) _taskCard(c, task, titles),
    ];
  }

  Widget _sectionTitle(DsColors c, String text) => Padding(
    padding: const EdgeInsets.only(bottom: DsSpacing.liGap),
    child: Text(
      text,
      style: DsTypography.smallStrong.copyWith(color: c.labelPrimary),
    ),
  );
  Widget _muted(DsColors c, String text) => Padding(
    padding: const EdgeInsets.only(bottom: DsSpacing.liGap),
    child: Text(
      text,
      style: DsTypography.caption.copyWith(color: c.labelTertiary),
    ),
  );
  Widget _memberRow(DsColors c, AgentTeamMember member) {
    final name = member.name.isEmpty ? member.id : member.name;
    final error = member.error ?? '';
    return Container(
      margin: const EdgeInsets.only(bottom: DsSpacing.liGap),
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsCardPadH,
        vertical: DsSpacing.cellPadV,
      ),
      decoration: BoxDecoration(
        color: c.settingsField,
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: DsSpacing.nestedListGap),
            child: Container(
              width: DsSpacing.drawerStatusDot,
              height: DsSpacing.drawerStatusDot,
              decoration: BoxDecoration(
                color: member.isFailed ? c.danger : c.chatStatusOk,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: DsSpacing.actionIconGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.smallStrong.copyWith(
                    color: c.labelPrimary,
                  ),
                ),
                Text(
                  '${teamRoleLabel(member.role)} · ${teamPhaseLabel(member.phase)}',
                  style: DsTypography.caption.copyWith(color: c.labelSecondary),
                ),
                if (error.isNotEmpty)
                  Text(
                    error,
                    style: DsTypography.caption.copyWith(
                      color: c.labelTertiary,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _taskCard(DsColors c, AgentTeamTask task, Map<String, String> titles) {
    final subject = task.subject.isEmpty ? task.id : task.subject;
    final blocked = <String>[for (final id in task.blockedBy) titles[id] ?? id]
        .where((title) => title.isNotEmpty)
        .toList();
    final owner = task.ownerName ?? '';
    return Container(
      margin: const EdgeInsets.only(bottom: DsSpacing.liGap),
      padding: const EdgeInsets.all(DsSpacing.settingsCardPadH),
      decoration: BoxDecoration(
        color: c.settingsSurface,
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  subject,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.smallStrong.copyWith(
                    color: c.labelPrimary,
                  ),
                ),
              ),
              const SizedBox(width: DsSpacing.liGap),
              _statusChip(c, task.status),
            ],
          ),
          if (task.description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: DsSpacing.nestedListGap),
              child: Text(
                task.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: DsTypography.caption.copyWith(color: c.labelSecondary),
              ),
            ),
          if (owner.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: DsSpacing.nestedListGap),
              child: Text(
                L10n.tr('ui-plugins.s44', {'owner': owner}),
                style: DsTypography.caption.copyWith(color: c.labelSecondary),
              ),
            ),
          if (blocked.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: DsSpacing.nestedListGap),
              child: Text(
                L10n.tr('ui-plugins.s45', {'items': blocked.join('、')}),
                style: DsTypography.caption.copyWith(color: c.labelSecondary),
              ),
            ),
          if (task.writeScopes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: DsSpacing.liGap),
              child: Wrap(
                spacing: DsSpacing.settingsChipGap,
                runSpacing: DsSpacing.settingsChipGap,
                children: [
                  for (final scope in task.writeScopes) _scopeChip(c, scope),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _statusChip(DsColors c, String status) {
    final color = _taskStatusColor(c, status);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsChipPadH,
        vertical: DsSpacing.nestedListGap,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: DsSpacing.statusTintAlpha),
        borderRadius: BorderRadius.circular(DsSpacing.settingsChipRadius),
      ),
      child: Text(
        teamTaskStatusLabel(status),
        style: DsTypography.caption.copyWith(color: color),
      ),
    );
  }

  Widget _scopeChip(DsColors c, String scope) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: DsSpacing.settingsChipPadH,
      vertical: DsSpacing.nestedListGap,
    ),
    decoration: BoxDecoration(
      color: c.settingsField,
      borderRadius: BorderRadius.circular(DsSpacing.settingsChipRadius),
    ),
    child: Text(
      scope,
      style: DsTypography.caption.copyWith(color: c.labelSecondary),
    ),
  );
}

/// 成员的 role 线值 → 中文（未知值原样保留）。
String teamRoleLabel(String raw) => switch (raw) {
  'lead' => L10n.tr('ui-plugins.s46'),
  'teammate' => L10n.tr('ui-plugins.s47'),
  _ => raw.isEmpty ? L10n.tr('ui-plugins.s47') : raw,
};

/// 成员的 phase 线值 → 中文（未知值原样保留）。
String teamPhaseLabel(String raw) => switch (raw) {
  'active' => L10n.tr('ui-plugins.s48'),
  'failed' => L10n.tr('ui-plugins.s3'),
  'idle' => L10n.tr('ui-plugins.s4'),
  'completed' => L10n.tr('ui-plugins.s2'),
  'pending' => L10n.tr('ui-plugins.s49'),
  _ => raw.isEmpty ? L10n.tr('ui-plugins.s50') : raw,
};

/// 任务 status 线值 → 中文（未知值原样保留）。
String teamTaskStatusLabel(String raw) => switch (raw) {
  'pending' => L10n.tr('ui-plugins.s51'),
  'in_progress' => L10n.tr('ui-plugins.s52'),
  'completed' => L10n.tr('ui-plugins.s53'),
  'blocked' => L10n.tr('ui-plugins.s54'),
  'failed' => L10n.tr('ui-plugins.s3'),
  _ => raw.isEmpty ? L10n.tr('ui-plugins.s50') : raw,
};

Color _taskStatusColor(DsColors c, String status) => switch (status) {
  'completed' => c.chatStatusOk,
  'failed' => c.danger,
  'blocked' => c.danger,
  'in_progress' => c.brand,
  _ => c.labelTertiary,
};

/// 三态 / 读取失败共用的空态面板：标题 + 说明 + 可选重试。
class _EmptyPanel extends StatelessWidget {
  const _EmptyPanel({
    required this.colors,
    required this.icon,
    required this.title,
    required this.note,
    this.onRetry,
  });

  final DsColors colors;
  final IconData icon;
  final String title;
  final String note;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final retry = onRetry;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.blockGap),
      child: Column(
        children: [
          Icon(icon, size: DsSpacing.fabSize, color: c.labelTertiary),
          const SizedBox(height: DsSpacing.liGap),
          Text(
            title,
            textAlign: TextAlign.center,
            style: DsTypography.smallStrong.copyWith(color: c.labelSecondary),
          ),
          const SizedBox(height: DsSpacing.nestedListGap),
          Text(
            note,
            textAlign: TextAlign.center,
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
          ),
          if (retry != null) ...[
            const SizedBox(height: DsSpacing.liGap),
            TextButton.icon(
              onPressed: retry,
              icon: const Icon(Icons.refresh, size: DsSpacing.actionIconSize),
              label: Text(L10n.tr('ui-plugins.s55')),
            ),
          ],
        ],
      ),
    );
  }
}
