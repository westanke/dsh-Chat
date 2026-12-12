/// 后台任务面板：打开拉 job-list，点条目拉 job-output，运行中任务确认后
/// 发 job-kill。数据来自 [JobsController]，配色只用 Ds token（宪法 §4）。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../design/l10n.dart';
import '../bridge/capabilities.dart';
import '../bridge/capability_gate.dart';
import '../bridge/gateway.dart';
import '../bridge/jobs.dart';
import '../design/tokens.dart';
import 'window_class.dart';

part 'jobs_detail.dart';

/// 打开后台任务面板。
Future<void> showJobsSheet(
  BuildContext context,
  JobsController controller,
  DsColors colors,
) {
  return showModalBottomSheet<void>(
    context: context,
    constraints: modalSheetConstraints(context),
    backgroundColor: colors.bgLayer1,
    isScrollControlled: true,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(DsSpacing.settingsCardRadius),
      ),
    ),
    builder: (_) => JobsSheet(controller: controller, colors: colors),
  );
}

/// 面板本体（公开给测试直接 pump）。
class JobsSheet extends StatefulWidget {
  const JobsSheet({super.key, required this.controller, required this.colors});

  final JobsController controller;
  final DsColors colors;

  @override
  State<JobsSheet> createState() => _JobsSheetState();
}

class _JobsSheetState extends State<JobsSheet> {
  String? _detailId;
  JobOutput? _output;
  String? _outputError;
  bool _outputLoading = false;
  bool _busy = false;

  DsColors get _c => widget.colors;
  JobsController get _ctrl => widget.controller;

  @override
  void initState() {
    super.initState();
    // 每次打开都重拉：桥侧推送没有回放，缓存可能是上一个连接留下的。
    unawaited(_ctrl.refresh());
  }

  Future<void> _open(JobInfo job) async {
    setState(() {
      _detailId = job.id;
      _output = null;
    });
    await _loadOutput(job.id);
  }

  /// 任务输出能力位（老桥没有 job-output 时行不可点，避免点了空等）。
  bool get _outputEnabled =>
      CapabilityGate.enabled(_ctrl.gateway, DsCapabilities.jobOutput);

  Future<void> _loadOutput(String jobId) async {
    if (!mounted) return;
    setState(() {
      _outputLoading = true;
      _outputError = null;
    });
    try {
      final out = await _ctrl.output(jobId);
      if (!mounted || _detailId != jobId) return;
      setState(() {
        _output = out;
        _outputLoading = false;
      });
    } on RequestException catch (e) {
      if (!mounted || _detailId != jobId) return;
      setState(() {
        _outputError = jobErrorMessage(e);
        _outputLoading = false;
      });
    }
  }

  Future<void> _stop(JobInfo job) async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _c.bgLayer1,
        title: Text(
          L10n.tr('ui-schedule.s119'),
          style: DsTypography.h4.copyWith(color: _c.labelPrimary),
        ),
        content: Text(
          L10n.tr('ui-schedule.s120', {'label': job.label}),
          style: DsTypography.small.copyWith(color: _c.labelSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(L10n.tr('ui-schedule.s55')),
          ),
          TextButton(
            key: const ValueKey('job-confirm-stop'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              L10n.tr('ui-schedule.s27'),
              style: TextStyle(color: _c.danger),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final killed = await _ctrl.kill(job.id);
      _snack(
        killed ? L10n.tr('ui-schedule.s121') : L10n.tr('ui-schedule.s122'),
      );
    } on RequestException catch (e) {
      _snack(jobErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _closeDetail() => setState(() {
    _detailId = null;
    _output = null;
    _outputError = null;
  });

  @override
  Widget build(BuildContext context) {
    // 固定 72% 屏高：任务列表可能很长，面板自己滚，不随内容跳高。
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.72,
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            final id = _detailId;
            final detail = id == null ? null : _ctrl.jobById(id);
            return Column(
              children: [
                _header(detail),
                Expanded(
                  child: detail == null ? _listBody() : _detailBody(detail),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _header(JobInfo? detail) {
    final c = _c;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpacing.screenPad),
      child: SizedBox(
        height: DsSpacing.topBarHeight,
        child: Row(
          children: [
            if (detail != null)
              IconButton(
                tooltip: L10n.tr('ui-schedule.s58'),
                icon: const Icon(Icons.arrow_back),
                color: c.labelPrimary,
                onPressed: _closeDetail,
              ),
            Expanded(
              child: Text(
                detail?.label ?? L10n.tr('ui-schedule.s123'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DsTypography.h4.copyWith(color: c.labelPrimary),
              ),
            ),
            IconButton(
              tooltip: L10n.tr('ui-schedule.s124'),
              icon: const Icon(Icons.refresh),
              color: c.labelSecondary,
              onPressed: _ctrl.loading
                  ? null
                  : () => unawaited(_ctrl.refresh()),
            ),
            if (detail != null) _statusChip(detail),
          ],
        ),
      ),
    );
  }

  Widget _listBody() {
    final error = _ctrl.error;
    if (!_ctrl.isLoaded) {
      return error == null ? _loading() : _message(error, retry: _ctrl.refresh);
    }
    final jobs = _ctrl.jobs;
    if (jobs.isEmpty && error == null) return _emptyBox();
    final running = _ctrl.runningJobs;
    final finished = _ctrl.finishedJobs;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        DsSpacing.screenPad,
        0,
        DsSpacing.screenPad,
        DsSpacing.blockGap,
      ),
      children: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: DsSpacing.liGap),
            child: Text(
              L10n.tr('ui-schedule.s125', {'error': error}),
              style: DsTypography.small.copyWith(color: _c.settingsWarnFg),
            ),
          ),
        if (running.isNotEmpty)
          _sectionTitle(L10n.tr('ui-schedule.s126'), running.length),
        for (final job in running)
          _row(job, onStop: () => unawaited(_stop(job))),
        if (finished.isNotEmpty)
          _sectionTitle(L10n.tr('ui-schedule.s127'), finished.length),
        for (final job in finished) _row(job),
      ],
    );
  }
}
