/// 「更新插件」流程：列版本 → 挑版本 → 更新 → 轮询（issue #10）。
///
/// 与安装分开成库：更新是「装新版、失败回滚旧版」两段，失败文案要说清
/// 回滚成没成，和安装的错误处理不是一回事；也守住 §7 的 500 行预算。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/gateway.dart';
import '../bridge/plugin_catalog.dart' show PluginVersionList;
import '../bridge/plugin_center.dart';
import '../bridge/plugin_models.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'plugin_install_stage.dart';
import 'window_class.dart';

/// 弹出「更新插件」底 sheet。
///
/// 先列版本，用户挑一个再更新。返回 true 表示**更新成功**。
/// 内核的更新是「装新版 → 失败回滚旧版」两段，所以进度同样要轮询
/// `installStatus`，而不是只看 `update` 的返回值。
Future<bool> showPluginUpdateSheet(
  BuildContext context, {
  required PluginCenter center,
  required PluginBundle bundle,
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
    builder: (_) =>
        _UpdateSheet(center: center, bundle: bundle, colors: colors),
  );
  return result ?? false;
}

class _UpdateSheet extends StatefulWidget {
  const _UpdateSheet({
    required this.center,
    required this.bundle,
    required this.colors,
  });

  final PluginCenter center;
  final PluginBundle bundle;
  final DsColors colors;

  @override
  State<_UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<_UpdateSheet> {
  InstallStage _stage = InstallStage.inspecting;
  String? _error;
  PluginVersionList? _versions;
  String? _picked;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    unawaited(_loadVersions());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  bool get _busy =>
      _stage == InstallStage.inspecting ||
      _stage == InstallStage.submitting ||
      _stage == InstallStage.running;

  Future<void> _loadVersions() async {
    setState(() {
      _stage = InstallStage.inspecting;
      _error = null;
    });
    try {
      final list = await widget.center.versions(widget.bundle.id);
      if (!mounted) return;
      setState(() {
        _versions = list;
        _stage = InstallStage.editing;
        // 默认选中比当前版本新的最高版本；没有就空着让用户自己挑。
        _picked = _newestAbove(list, widget.bundle.version);
      });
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
        _error = L10n.tr('ui-plugins.s182');
      });
    }
  }

  /// 比 [current] 更高的最高版本；都没有就返回 null。
  String? _newestAbove(PluginVersionList list, String current) {
    String? best;
    for (final info in list.versions) {
      if (info.version.isEmpty || info.prerelease) continue;
      if (_compareVersion(info.version, current) <= 0) continue;
      if (best == null || _compareVersion(info.version, best) > 0) {
        best = info.version;
      }
    }
    return best;
  }

  /// 语义化版本比较（只认数字段，`1.2.3-beta` 按 1.2.3 算）。
  static int _compareVersion(String a, String b) {
    List<int> parts(String v) => v
        .split('-')
        .first
        .split('.')
        .map((part) => int.tryParse(part) ?? 0)
        .toList();
    final left = parts(a);
    final right = parts(b);
    for (var i = 0; i < 3; i++) {
      final l = i < left.length ? left[i] : 0;
      final r = i < right.length ? right[i] : 0;
      if (l != r) return l.compareTo(r);
    }
    return 0;
  }

  Future<void> _update() async {
    final version = _picked;
    if (version == null) return;
    final installId = 'upd-${DateTime.now().microsecondsSinceEpoch}';
    setState(() {
      _stage = InstallStage.submitting;
      _error = null;
    });
    try {
      final result = await widget.center.update(
        name: widget.bundle.id,
        version: version,
      );
      if (!mounted) return;
      if (result.result.application == PluginApplication.failed) {
        setState(() {
          _stage = InstallStage.failed;
          // 更新失败可能已经回滚；把这件事说清楚，别让用户以为还是旧版可用。
          _error = result.restoreFailed
              ? L10n.tr('ui-plugins.s183', {'name': widget.bundle.displayTitle})
              : (result.result.error?.displayText ??
                    L10n.tr('ui-plugins.s184'));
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
        _error = L10n.tr('ui-plugins.s185');
      });
    }
  }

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
        if (change == null) return;
        if (change.application == PluginApplication.failed) {
          timer.cancel();
          setState(() {
            _stage = InstallStage.failed;
            _error = change.error?.displayText ?? L10n.tr('ui-plugins.s184');
          });
          return;
        }
        if (change.application == PluginApplication.cancelled) {
          timer.cancel();
          setState(() {
            _stage = InstallStage.failed;
            _error = L10n.tr('ui-plugins.s186');
          });
          return;
        }
        timer.cancel();
        setState(() => _stage = InstallStage.done);
      } catch (_) {
        // 单次失败不打断轮询。
      }
      if (elapsed >= budget) {
        timer.cancel();
        if (!mounted) return;
        setState(() {
          _stage = InstallStage.failed;
          _error = L10n.tr('ui-plugins.s187');
        });
      }
    });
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
          bottom:
              DsSpacing.nestedListGap + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              L10n.tr('ui-plugins.s188', {'name': widget.bundle.displayTitle}),
              style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
            ),
            const SizedBox(height: DsSpacing.settingsChipGap),
            Text(
              L10n.tr('ui-plugins.s189', {
                'version': widget.bundle.version.isEmpty
                    ? L10n.tr('ui-plugins.s50')
                    : widget.bundle.version,
              }),
              style: DsTypography.small.copyWith(color: c.labelTertiary),
            ),
            const SizedBox(height: DsSpacing.liGap),
            if (_stage == InstallStage.inspecting)
              _progressRow(c, L10n.tr('ui-plugins.s190'))
            else if (_stage == InstallStage.editing)
              _versionPicker(c)
            else if (_stage == InstallStage.running ||
                _stage == InstallStage.submitting)
              _progressRow(c, L10n.tr('ui-plugins.s191'))
            else if (_stage == InstallStage.done)
              Text(
                L10n.tr('ui-plugins.s192', {'version': _picked}),
                style: DsTypography.small.copyWith(color: c.labelSecondary),
              ),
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

  Widget _versionPicker(DsColors c) {
    final list = _versions;
    if (list == null || list.versions.isEmpty) {
      return Text(
        list?.reason.isNotEmpty == true
            ? list!.reason
            : L10n.tr('ui-plugins.s193'),
        style: DsTypography.small.copyWith(color: c.labelTertiary),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 220),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (final info in list.versions)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                selected: _picked == info.version,
                leading: Icon(
                  _picked == info.version
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: DsSpacing.fabIconSize,
                  color: _picked == info.version ? c.brand : c.labelTertiary,
                ),
                onTap: () => setState(() => _picked = info.version),
                title: Text(
                  info.version,
                  style: DsTypography.small.copyWith(color: c.labelPrimary),
                ),
                subtitle: (info.prerelease || info.deprecated != null)
                    ? Text(
                        info.deprecated != null
                            ? L10n.tr('ui-plugins.s194', {
                                'note': info.deprecated!,
                              })
                            : L10n.tr('ui-plugins.s195'),
                        style: DsTypography.caption.copyWith(
                          color: c.settingsWarnFg,
                        ),
                      )
                    : null,
              ),
          ],
        ),
      ),
    );
  }

  Widget _actions(DsColors c) {
    if (_stage == InstallStage.done) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: <Widget>[
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(L10n.tr('ui-plugins.s2')),
          ),
        ],
      );
    }
    if (_stage == InstallStage.inspecting) return const SizedBox.shrink();
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: <Widget>[
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(
            _busy ? L10n.tr('ui-plugins.s196') : L10n.tr('ui-plugins.s108'),
          ),
        ),
        const SizedBox(width: DsSpacing.liGap),
        FilledButton(
          onPressed: _stage == InstallStage.editing && _picked != null
              ? () => unawaited(_update())
              : null,
          child: Text(L10n.tr('ui-plugins.s197')),
        ),
      ],
    );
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
