part of 'jobs_sheet.dart';

// 从 jobs_sheet.dart 拆出（宪法 §7 控行数）：详情面板与任务行渲染。
// 用 extension 而不是散在库顶层的函数——同库内仍是 `_JobsSheetState` 的成员，
// 私有字段与 `_c`/`_ctrl` 照旧可见（照 composer_build.dart 的既有写法）。
extension _JobsDetail on _JobsSheetState {
  Widget _detailBody(JobInfo job) {
    // 命令本体放在详情里完整显示（列表与标题栏都是单行省略）。
    //
    // 后台任务面板原来只有 1 行标题 + 元信息 + 输出，命令一长就只剩开头一截，
    // 用户看不到自己让 agent 跑的是哪条命令（2026-12-03 真机反馈）。
    // 这里给可换行、可长按复制的正文，不受 1 行限制；桥的 `JobView` 只有
    // `label` 一个文本字段，所以能显示的全文上限由它决定。
    final command = job.label.trim();
    final meta = <String>[
      L10n.tr('ui-schedule.s18', {
        'kind': job.kind,
        'time': formatJobTime(job.startedAt),
      }),
      if (job.owner?.isNotEmpty ?? false)
        L10n.tr('ui-schedule.s19', {'owner': job.owner}),
      if (job.detail?.isNotEmpty ?? false)
        L10n.tr('ui-schedule.s20', {'detail': job.detail}),
    ].join('\n');
    return Column(
      children: [
        if (command.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              DsSpacing.screenPad,
              0,
              DsSpacing.screenPad,
              DsSpacing.liGap,
            ),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(DsSpacing.codeBlockPad),
              decoration: BoxDecoration(
                color: _c.mdCodeBlockBg,
                borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxHeight: DsSpacing.jobCommandMaxHeight,
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    command,
                    style: DsTypography.codeBlock.copyWith(
                      fontFamily: DsTypography.codeFamily,
                      color: _c.mdCodeBlockText,
                    ),
                  ),
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            DsSpacing.screenPad,
            0,
            DsSpacing.screenPad,
            DsSpacing.liGap,
          ),
          child: Text(
            meta,
            style: DsTypography.caption.copyWith(color: _c.labelTertiary),
          ),
        ),
        Expanded(child: _outputBody(job)),
      ],
    );
  }

  Widget _outputBody(JobInfo job) {
    final c = _c;
    if (_outputLoading) return _loading();
    final error = _outputError;
    if (error != null) {
      return _message(error, retry: () => unawaited(_loadOutput(job.id)));
    }
    final output = _output;
    if (output == null || output.isEmpty) {
      return _message(L10n.tr('ui-schedule.s21'));
    }
    final warn = output.truncated;
    return Column(
      children: [
        Expanded(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: DsSpacing.screenPad),
            padding: const EdgeInsets.all(DsSpacing.codeBlockPad),
            decoration: BoxDecoration(
              color: c.mdCodeBlockBg,
              borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                output.output,
                style: DsTypography.codeBlock.copyWith(
                  fontFamily: DsTypography.codeFamily,
                  color: c.mdCodeBlockText,
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(DsSpacing.liGap),
          child: Row(
            children: [
              Icon(
                warn ? Icons.info_outline : Icons.notes,
                size: DsSpacing.chipIconSize,
                color: warn ? c.settingsWarnFg : c.labelTertiary,
              ),
              const SizedBox(width: DsSpacing.chipIconGap),
              Expanded(
                child: Text(
                  warn
                      ? L10n.tr('ui-schedule.s22')
                      : L10n.tr('ui-schedule.s23', {
                          'count': output.output.length,
                        }),
                  style: DsTypography.caption.copyWith(
                    color: warn ? c.settingsWarnFg : c.labelTertiary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sectionTitle(String title, int count) {
    return Padding(
      padding: const EdgeInsets.only(
        top: DsSpacing.blockGap,
        bottom: DsSpacing.liGap,
      ),
      child: Text(
        '$title · $count',
        style: DsTypography.caption.copyWith(color: _c.labelTertiary),
      ),
    );
  }

  Widget _loading() => Center(
    child: SizedBox(
      width: 20,
      height: 20,
      child: CircularProgressIndicator(strokeWidth: 2, color: _c.brand),
    ),
  );

  Widget _message(String text, {VoidCallback? retry}) {
    final c = _c;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: DsSpacing.screenPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: DsTypography.small.copyWith(
                color: retry == null ? c.labelTertiary : c.settingsWarnFg,
              ),
            ),
            if (retry != null)
              TextButton(
                onPressed: retry,
                child: Text(L10n.tr('ui-schedule.s24')),
              ),
          ],
        ),
      ),
    );
  }

  Widget _emptyBox() {
    final c = _c;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: DsSpacing.screenPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bolt_outlined, size: 36, color: c.labelTertiary),
            const SizedBox(height: 8),
            Text(
              L10n.tr('ui-schedule.s25'),
              style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
            ),
            const SizedBox(height: 4),
            Text(
              L10n.tr('ui-schedule.s26'),
              style: DsTypography.small.copyWith(color: c.labelTertiary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(JobInfo job, {VoidCallback? onStop}) {
    final c = _c;
    // 老桥缺 job-kill 位时不给按钮（点了只会永挂等应答）。
    final stop = CapabilityGate.enabled(_ctrl.gateway, DsCapabilities.jobKill)
        ? onStop
        : null;
    final progress = job.progressLine;
    final start = formatJobTime(job.startedAt);
    final end = job.finishedAt;
    return Material(
      color: c.none,
      child: InkWell(
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
        onTap: _outputEnabled ? () => unawaited(_open(job)) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                _jobIcon(job.kind),
                size: DsSpacing.menuIconSize,
                color: job.isLive ? c.brand : c.labelTertiary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            job.label.isEmpty ? job.id : job.label,
                            // 两行：命令常常长过一屏宽，只露一行等于只看到
                            // 解释器路径（2026-12-03 真机反馈）。
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: DsTypography.smallStrong.copyWith(
                              color: c.labelPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _statusChip(job),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      end == null ? start : '$start — ${formatJobTime(end)}',
                      style: DsTypography.caption.copyWith(
                        color: c.labelTertiary,
                      ),
                    ),
                    if (progress.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        progress,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: DsTypography.caption.copyWith(
                          color: c.labelSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (stop != null) ...[
                const SizedBox(width: 4),
                TextButton(
                  key: ValueKey('job-stop-${job.id}'),
                  onPressed: _busy ? null : stop,
                  child: Text(
                    L10n.tr('ui-schedule.s27'),
                    style: TextStyle(color: c.danger),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusChip(JobInfo job) {
    final c = _c;
    final (Color bg, Color fg) = switch (job.phase) {
      JobPhase.running => (c.chipSelectedBg, c.chipSelectedFg),
      JobPhase.failed => (c.settingsWarnBg, c.danger),
      JobPhase.finished => (c.bgOverlay, c.labelTertiary),
    };
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.chipPadH,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(DsSpacing.chipRadius),
      ),
      child: Text(
        job.status.label,
        style: DsTypography.caption.copyWith(color: fg),
      ),
    );
  }

  IconData _jobIcon(String kind) => switch (kind) {
    'subagent' => Icons.smart_toy_outlined,
    'bash' || 'shell' || 'command' => Icons.terminal,
    _ => Icons.bolt,
  };
}
