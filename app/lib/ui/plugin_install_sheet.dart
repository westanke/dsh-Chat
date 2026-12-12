/// 插件安装与更新流程：预检 → 安装/更新 → 进度 → 结果（issue #10）。
///
/// 独立成库的理由是行数纪律：`plugins_panel.dart` 已接近 500 行。
/// 内核的安装是**异步任务**：`installBundle` 回执只代表「任务已受理」，
/// 真正的结果要轮询 `pluginManager/waitForInstall`（桥帧 `plugin-install-status`）。
/// 所以这里是一个小状态机，不是「点一下等一个返回值」。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/gateway.dart';
import '../bridge/plugin_center.dart';
import '../bridge/plugin_models.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'plugin_install_stage.dart';
import 'window_class.dart';

/// 弹出「添加插件」底 sheet。
///
/// 返回 true 表示**装成了**（调用方据此刷新列表）。
Future<bool> showPluginInstallSheet(
  BuildContext context, {
  required PluginCenter center,
  required DsColors colors,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    constraints: modalSheetConstraints(context),
    backgroundColor: colors.bgLayer1,
    isScrollControlled: true,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(DsSpacing.settingsCardRadius),
      ),
    ),
    builder: (_) => _InstallSheet(center: center, colors: colors),
  );
  return result ?? false;
}

class _InstallSheet extends StatefulWidget {
  const _InstallSheet({required this.center, required this.colors});

  final PluginCenter center;
  final DsColors colors;

  @override
  State<_InstallSheet> createState() => _InstallSheetState();
}

class _InstallSheetState extends State<_InstallSheet> {
  final TextEditingController _spec = TextEditingController();

  InstallStage _stage = InstallStage.editing;
  String? _error;
  PluginInspection? _inspection;
  String? _installId;

  /// 轮询用的定时器；离开页面必须取消，否则会对着已关的 sheet 刷。
  Timer? _poll;

  @override
  void dispose() {
    _poll?.cancel();
    _spec.dispose();
    super.dispose();
  }

  bool get _busy =>
      _stage == InstallStage.inspecting ||
      _stage == InstallStage.submitting ||
      _stage == InstallStage.running;

  Future<void> _inspect() async {
    final spec = _spec.text.trim();
    if (spec.isEmpty) return;
    setState(() {
      _stage = InstallStage.inspecting;
      _error = null;
      _inspection = null;
    });
    try {
      final inspection = await widget.center.inspect(spec);
      if (!mounted) return;
      setState(() {
        _inspection = inspection;
        _stage = inspection.accepted
            ? InstallStage.editing
            : InstallStage.refused;
      });
    } on RequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = InstallStage.editing;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _stage = InstallStage.editing;
        _error = L10n.tr('ui-plugins.s161');
      });
    }
  }

  Future<void> _install() async {
    final spec = _spec.text.trim();
    if (spec.isEmpty) return;
    // installId 自己铸：不传的话内核会另铸一个，之后就查不到这次安装的进度。
    final installId = 'app-${DateTime.now().microsecondsSinceEpoch}';
    setState(() {
      _stage = InstallStage.submitting;
      _error = null;
      _installId = installId;
    });
    try {
      final result = await widget.center.install(spec, installId: installId);
      if (!mounted) return;
      // 内核回执若是 failed，就不必再轮询了。
      if (result.result.application == PluginApplication.failed) {
        setState(() {
          _stage = InstallStage.failed;
          _error =
              result.result.error?.displayText ?? L10n.tr('ui-plugins.s162');
        });
        return;
      }
      setState(() => _stage = InstallStage.running);
      _startPolling(installId);
    } on RequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = InstallStage.failed;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _stage = InstallStage.failed;
        _error = L10n.tr('ui-plugins.s163');
      });
    }
  }

  /// 每 1.5 秒查一次进度，最多 2 分钟（装大包 + 构建可能要一两分钟）。
  void _startPolling(String installId) {
    _poll?.cancel();
    var elapsed = Duration.zero;
    const tick = Duration(milliseconds: 1500);
    const budget = Duration(minutes: 2);
    _poll = Timer.periodic(tick, (timer) async {
      elapsed += tick;
      try {
        final change = await widget.center.installStatus(installId);
        if (!mounted) {
          timer.cancel();
          return;
        }
        if (change == null) {
          // 内核还没有这次任务的记录，下一轮再看。
          return;
        }
        if (change.application == PluginApplication.failed) {
          timer.cancel();
          setState(() {
            _stage = InstallStage.failed;
            _error = change.error?.displayText ?? L10n.tr('ui-plugins.s162');
          });
          return;
        }
        if (change.application == PluginApplication.cancelled) {
          timer.cancel();
          setState(() {
            _stage = InstallStage.failed;
            _error = L10n.tr('ui-plugins.s164');
          });
          return;
        }
        // applied / restart-required / overridden 都算装上了。
        timer.cancel();
        setState(() => _stage = InstallStage.done);
      } catch (_) {
        // 单次查询失败不打断轮询；超预算再说。
      }
      if (elapsed >= budget) {
        timer.cancel();
        if (!mounted) return;
        setState(() {
          _stage = InstallStage.failed;
          _error = L10n.tr('ui-plugins.s165');
        });
      }
    });
  }

  Future<void> _cancel() async {
    final id = _installId;
    if (id == null) return;
    try {
      final out = await widget.center.cancelInstall(id);
      if (!mounted) return;
      _poll?.cancel();
      setState(() {
        _stage = InstallStage.failed;
        _error = out.status == 'too-late'
            ? L10n.tr('ui-plugins.s166')
            : L10n.tr('ui-plugins.s164');
      });
    } on RequestException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: DsSpacing.nestedListGap,
          right: DsSpacing.nestedListGap,
          top: DsSpacing.nestedListGap,
          // 键盘弹起时把输入框顶上来。
          bottom:
              DsSpacing.nestedListGap + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              L10n.tr('ui-plugins.s122'),
              style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
            ),
            const SizedBox(height: DsSpacing.settingsChipGap),
            Text(
              '${L10n.tr('ui-plugins.s167')}'
              '${L10n.tr('ui-plugins.s168')}',
              style: DsTypography.small.copyWith(color: c.labelTertiary),
            ),
            const SizedBox(height: DsSpacing.liGap),
            _input(c),
            if (_inspection != null &&
                _stage == InstallStage.editing) ...<Widget>[
              const SizedBox(height: DsSpacing.liGap),
              _inspectionCard(c, _inspection!),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: DsSpacing.liGap),
              Text(
                _error!,
                style: DsTypography.small.copyWith(color: c.settingsWarnFg),
              ),
            ],
            const SizedBox(height: DsSpacing.liGap),
            _actions(c),
          ],
        ),
      ),
    );
  }

  Widget _input(DsColors c) {
    return TextField(
      controller: _spec,
      enabled: !_busy,
      autocorrect: false,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) =>
          _stage == InstallStage.editing ? unawaited(_inspect()) : null,
      style: DsTypography.base.copyWith(color: c.labelPrimary),
      decoration: InputDecoration(
        isDense: true,
        hintText: L10n.tr('ui-plugins.s169'),
        hintStyle: DsTypography.base.copyWith(color: c.labelTertiary),
        filled: true,
        fillColor: c.bgOverlay,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.nestedListGap,
          vertical: DsSpacing.liGap,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _inspectionCard(DsColors c, PluginInspection inspection) {
    final rows = <String>[
      if (inspection.name.isNotEmpty)
        L10n.tr('ui-plugins.s170', {'name': inspection.name}),
      if (inspection.version.isNotEmpty)
        L10n.tr('ui-plugins.s171', {'version': inspection.version}),
      if (inspection.registry.isNotEmpty)
        L10n.tr('ui-plugins.s172', {'registry': inspection.registry}),
    ];
    return Container(
      padding: const EdgeInsets.all(DsSpacing.nestedListGap),
      decoration: BoxDecoration(
        color: c.settingsSurface,
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (final row in rows)
            Text(
              row,
              style: DsTypography.small.copyWith(color: c.labelSecondary),
            ),
          if (inspection.bundle == false)
            Text(
              L10n.tr('ui-plugins.s173'),
              style: DsTypography.small.copyWith(color: c.settingsWarnFg),
            ),
        ],
      ),
    );
  }

  Widget _actions(DsColors c) {
    final canInstall =
        _stage == InstallStage.editing &&
        _inspection?.accepted == true &&
        _inspection?.bundle != false;
    switch (_stage) {
      case InstallStage.inspecting:
      case InstallStage.submitting:
        return _progressRow(
          c,
          _stage == InstallStage.inspecting
              ? L10n.tr('ui-plugins.s174')
              : L10n.tr('ui-plugins.s175'),
        );
      case InstallStage.running:
        return Row(
          children: <Widget>[
            const SizedBox(
              width: DsSpacing.fabIconSize,
              height: DsSpacing.fabIconSize,
              child: CircularProgressIndicator(
                strokeWidth: DsSpacing.quoteBarWidth,
              ),
            ),
            const SizedBox(width: DsSpacing.liGap),
            Expanded(
              child: Text(
                L10n.tr('ui-plugins.s176'),
                style: DsTypography.small.copyWith(color: c.labelSecondary),
              ),
            ),
            TextButton(
              onPressed: () => unawaited(_cancel()),
              child: Text(L10n.tr('ui-plugins.s177')),
            ),
          ],
        );
      case InstallStage.done:
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(L10n.tr('ui-plugins.s2')),
            ),
          ],
        );
      case InstallStage.failed:
      case InstallStage.refused:
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            TextButton(
              onPressed: () => setState(() {
                _stage = InstallStage.editing;
                _error = null;
                _inspection = null;
              }),
              child: Text(L10n.tr('ui-plugins.s178')),
            ),
            const SizedBox(width: DsSpacing.liGap),
            FilledButton(
              onPressed: () => unawaited(_inspect()),
              child: Text(L10n.tr('ui-plugins.s179')),
            ),
          ],
        );
      case InstallStage.editing:
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(L10n.tr('ui-plugins.s108')),
            ),
            const SizedBox(width: DsSpacing.liGap),
            FilledButton(
              onPressed: canInstall ? () => unawaited(_install()) : null,
              child: Text(
                _inspection == null
                    ? L10n.tr('ui-plugins.s180')
                    : L10n.tr('ui-plugins.s181'),
              ),
            ),
          ],
        );
    }
  }

  Widget _progressRow(DsColors c, String label) {
    return Row(
      children: <Widget>[
        const SizedBox(
          width: DsSpacing.fabIconSize,
          height: DsSpacing.fabIconSize,
          child: CircularProgressIndicator(
            strokeWidth: DsSpacing.quoteBarWidth,
          ),
        ),
        const SizedBox(width: DsSpacing.liGap),
        Text(
          label,
          style: DsTypography.small.copyWith(color: c.labelSecondary),
        ),
      ],
    );
  }
}
