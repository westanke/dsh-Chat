// 插件版本豁免（2026-12-11）：让用户对某个「包@版本」在指定 DSH 运行时上放行。
//
// 事实来源：bridge `src/host/ws-plugins.ts`（plugin-version-exemptions /
// plugin-version-exemption-set）与内核 `dsh-plugin-manager` 的
// `listVersionExemptions()` / `setVersionExemption()`：
//   - `packageVersion` 是「包名@版本」，不是插件名；
//   - `runtimeVersion` 是当前 DSH 精确版本（撤销时允许给旧版本）；
//   - **授予必须带 acceptRisk**，撤销不需要——所以风险确认只在授予那条路上。
//
// 这份豁免是「明知版本不满足也放行」，可能崩溃、可能丢数据。界面必须把这句话
// 摆在提交按钮旁边，而不是藏在说明里。
import 'dart:async';

import 'package:material_ui/material_ui.dart';

// show 只带类型名、不带扩展：`hostInfo()` 在 GatewayCommandFrames 上，必须一起 show。
import '../bridge/command_frames.dart' show GatewayCommandFrames, HostInfo;
import '../bridge/gateway.dart';
import '../bridge/plugin_catalog.dart' show PluginVersionExemptions;
import '../bridge/plugin_center.dart';
import '../design/tokens.dart';

/// 「豁免」页签：列当前生效的豁免，并允许新增/撤销。
class PluginsExemptionsTab extends StatefulWidget {
  const PluginsExemptionsTab({
    super.key,
    required this.center,
    required this.colors,
  });

  final PluginCenter center;
  final DsColors colors;

  @override
  State<PluginsExemptionsTab> createState() => _PluginsExemptionsTabState();
}

class _PluginsExemptionsTabState extends State<PluginsExemptionsTab> {
  bool _loading = true;
  String? _error;

  /// 包名 → 放行的版本列表。
  Map<String, List<String>> _items = const <String, List<String>>{};

  /// 内核回的建议（例如某条豁免已随内核升级失效）。
  List<String> _warnings = const <String>[];

  /// 当前 DSH 运行时版本，授予豁免时要写进 `runtimeVersion`。
  String _runtime = '';

  /// 正在撤销的「包名@版本」，防连点。
  final Set<String> _busy = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final gw = widget.center.gateway;
      // 运行时版本拿不到也照样能列/撤销，只是不能授予——所以两条请求互不牵连。
      final results = await Future.wait<Object>(<Future<Object>>[
        widget.center.versionExemptions(),
        gw.hostInfo(),
      ]);
      if (!mounted) return;
      final exemptions = results[0] as PluginVersionExemptions;
      final host = results[1] as HostInfo;
      setState(() {
        _items = exemptions.exemptions;
        _warnings = exemptions.warnings;
        _runtime = host.dshVersion;
        _loading = false;
      });
    } on RequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _error = '读取版本豁免失败';
        _loading = false;
      });
    }
  }

  Future<void> _grant() async {
    final input = await showDialog<_ExemptionInput>(
      context: context,
      builder: (dialogContext) => _GrantDialog(
        colors: widget.colors,
        runtime: _runtime,
      ),
    );
    if (input == null) return;
    try {
      await widget.center.setVersionExemption(
        packageVersion: input.packageVersion,
        runtimeVersion: input.runtimeVersion,
        enabled: true,
        // 对话框里已勾选风险确认，这里显式传，别指望默认值。
        acceptRisk: true,
      );
      _toast('已放行 ${input.packageVersion}');
      await _load();
    } on RequestException catch (e) {
      _toast(e.message);
    } on Object {
      _toast('授予豁免失败，请重试');
    }
  }

  Future<void> _revoke(String packageVersion, String runtimeVersion) async {
    final key = '$packageVersion@$runtimeVersion';
    setState(() => _busy.add(key));
    try {
      await widget.center.setVersionExemption(
        packageVersion: packageVersion,
        runtimeVersion: runtimeVersion,
        enabled: false,
      );
      _toast('已撤销 $packageVersion 的豁免');
      await _load();
    } on RequestException catch (e) {
      _toast(e.message);
    } on Object {
      _toast('撤销豁免失败，请重试');
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    if (_loading) {
      return SizedBox(
        height: DsSpacing.settingsRowMinHeight * 2,
        child: Center(
          child: SizedBox(
            width: DsSpacing.fabIconSize,
            height: DsSpacing.fabIconSize,
            child: CircularProgressIndicator(color: c.labelTertiary),
          ),
        ),
      );
    }
    if (_error != null) {
      return _ExemptionError(
        colors: c,
        message: _error!,
        onRetry: () => unawaited(_load()),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _riskBanner(c),
        const SizedBox(height: DsSpacing.liGap),
        if (_items.isEmpty)
          _emptyRow(c)
        else
          for (final entry in _items.entries) ...<Widget>[
            for (final runtime in entry.value)
              _ExemptionRow(
                colors: c,
                packageName: entry.key,
                runtimeVersion: runtime,
                busy: _busy.contains('${entry.key}@$runtime'),
                onRevoke: () => unawaited(_revoke(entry.key, runtime)),
              ),
            const SizedBox(height: DsSpacing.liGap),
          ],
        if (_warnings.isNotEmpty) ...<Widget>[
          const SizedBox(height: DsSpacing.liGap),
          for (final w in _warnings)
            Padding(
              padding: const EdgeInsets.only(bottom: DsSpacing.settingsChipGap),
              child: Text(
                w,
                style: DsTypography.caption.copyWith(color: c.labelTertiary),
              ),
            ),
        ],
        const SizedBox(height: DsSpacing.liGap),
        FilledButton(
          onPressed: _runtime.isEmpty ? null : () => unawaited(_grant()),
          child: const Text('新增豁免'),
        ),
        if (_runtime.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: DsSpacing.settingsChipGap),
            child: Text(
              '读不到主机运行时版本，暂时无法新增豁免',
              style: DsTypography.caption.copyWith(color: c.labelTertiary),
            ),
          ),
      ],
    );
  }

  Widget _riskBanner(DsColors c) {
    return Container(
      padding: const EdgeInsets.all(DsSpacing.nestedListGap),
      decoration: BoxDecoration(
        color: c.settingsWarnBg,
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            Icons.warning_amber_outlined,
            size: DsSpacing.fabIconSize,
            color: c.settingsWarnFg,
          ),
          const SizedBox(width: DsSpacing.settingsIconGap),
          Expanded(
            child: Text(
              '版本豁免会让不满足版本要求的插件照常加载，'
              '可能导致宿主崩溃或数据丢失。只在确知安全时放行。',
              style: DsTypography.caption.copyWith(color: c.settingsWarnFg),
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyRow(DsColors c) {
    return Container(
      padding: const EdgeInsets.all(DsSpacing.nestedListGap),
      decoration: BoxDecoration(
        color: c.bgOverlay.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      ),
      child: Text(
        '当前没有生效的版本豁免',
        style: DsTypography.base.copyWith(color: c.labelTertiary),
      ),
    );
  }
}

class _ExemptionRow extends StatelessWidget {
  const _ExemptionRow({
    required this.colors,
    required this.packageName,
    required this.runtimeVersion,
    required this.busy,
    required this.onRevoke,
  });

  final DsColors colors;
  final String packageName;
  final String runtimeVersion;
  final bool busy;
  final VoidCallback onRevoke;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Container(
      padding: const EdgeInsets.all(DsSpacing.nestedListGap),
      decoration: BoxDecoration(
        color: c.bgOverlay.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  packageName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.base.copyWith(color: c.labelPrimary),
                ),
                Text(
                  'DSH $runtimeVersion',
                  style: DsTypography.caption.copyWith(color: c.labelTertiary),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: busy ? null : onRevoke,
            child: const Text('撤销'),
          ),
        ],
      ),
    );
  }
}

class _ExemptionError extends StatelessWidget {
  const _ExemptionError({
    required this.colors,
    required this.message,
    required this.onRetry,
  });

  final DsColors colors;
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Container(
      padding: const EdgeInsets.all(DsSpacing.nestedListGap),
      decoration: BoxDecoration(
        color: c.bgOverlay.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              message,
              style: DsTypography.caption.copyWith(color: c.labelTertiary),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}

/// 对话框收集到的两个值。
class _ExemptionInput {
  const _ExemptionInput({
    required this.packageVersion,
    required this.runtimeVersion,
  });

  final String packageVersion;
  final String runtimeVersion;
}

/// 新增豁免对话框：包名@版本 + 运行时版本 + 风险确认勾选。
///
/// 确认框是**按钮可用性**的前置条件，不是「点完再问一遍」——内核要求
/// `acceptRisk: true` 才肯授予，界面就不该给一个点了必然失败的按钮。
class _GrantDialog extends StatefulWidget {
  const _GrantDialog({required this.colors, required this.runtime});

  final DsColors colors;
  final String runtime;

  @override
  State<_GrantDialog> createState() => _GrantDialogState();
}

class _GrantDialogState extends State<_GrantDialog> {
  final TextEditingController _pkg = TextEditingController();
  final TextEditingController _runtime = TextEditingController();
  bool _accepted = false;

  @override
  void initState() {
    super.initState();
    _runtime.text = widget.runtime;
    _pkg.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _pkg.dispose();
    _runtime.dispose();
    super.dispose();
  }

  bool get _canSubmit =>
      _accepted && _pkg.text.trim().isNotEmpty && _runtime.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return AlertDialog(
      title: const Text('新增版本豁免'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            TextField(
              controller: _pkg,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '包名@版本',
                hintText: '例如 @scope/plugin@1.2.3',
              ),
            ),
            const SizedBox(height: DsSpacing.liGap),
            TextField(
              controller: _runtime,
              decoration: const InputDecoration(labelText: 'DSH 运行时版本'),
            ),
            const SizedBox(height: DsSpacing.liGap),
            CheckboxListTile(
              value: _accepted,
              onChanged: (v) => setState(() => _accepted = v ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(
                '我知道这可能导致崩溃与数据丢失',
                style: DsTypography.caption.copyWith(color: c.labelPrimary),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _canSubmit
              ? () => Navigator.of(context).pop(
                    _ExemptionInput(
                      packageVersion: _pkg.text.trim(),
                      runtimeVersion: _runtime.text.trim(),
                    ),
                  )
              : null,
          child: const Text('放行'),
        ),
      ],
    );
  }
}
