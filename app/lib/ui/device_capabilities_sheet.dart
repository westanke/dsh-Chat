/// 「手机能力」设置面板（device-tools 的 UI 面）。
///
/// 数据与动作全部走 [DeviceToolsBinder]：模块是否可用、权限状态来自原生
/// `describe`；拨开关 → 申请权限 → 带 `permissionChanges` 重新登记。
///
/// 入口由调用方决定（建议挂在设置/更多菜单里）：
/// ```dart
/// showDeviceCapabilitiesSheet(context, binder: deviceToolsBinder);
/// ```
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/device_tools.dart';
import '../bridge/device_tools_binder.dart';
import '../bridge/device_tools_native.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'window_class.dart';

/// 模块的人话名称（登记用的 id 在 [DeviceToolModule.wire]）。
final Map<DeviceToolModule, String> _moduleLabels = <DeviceToolModule, String>{
  DeviceToolModule.calendar: L10n.tr('ui-plugins.s76'),
  DeviceToolModule.reminders: L10n.tr('ui-plugins.s77'),
  DeviceToolModule.location: L10n.tr('ui-plugins.s78'),
  DeviceToolModule.photos: L10n.tr('ui-plugins.s79'),
  DeviceToolModule.music: L10n.tr('ui-plugins.s80'),
  DeviceToolModule.health: L10n.tr('ui-plugins.s81'),
  DeviceToolModule.alarms: L10n.tr('ui-plugins.s82'),
};

/// 面板里每个模块的一句话说明。
final Map<DeviceToolModule, String> _moduleHints = <DeviceToolModule, String>{
  DeviceToolModule.calendar: L10n.tr('ui-plugins.s83'),
  DeviceToolModule.reminders: L10n.tr('ui-plugins.s84'),
  DeviceToolModule.location: L10n.tr('ui-plugins.s85'),
  DeviceToolModule.photos: L10n.tr('ui-plugins.s86'),
  DeviceToolModule.music: L10n.tr('ui-plugins.s87'),
  DeviceToolModule.health: L10n.tr('ui-plugins.s88'),
  DeviceToolModule.alarms: L10n.tr('ui-plugins.s89'),
};

/// 弹出「手机能力」面板。
void showDeviceCapabilitiesSheet(
  BuildContext context, {
  required DeviceToolsBinder binder,
}) {
  final colors = DsColors(Theme.of(context).brightness == Brightness.dark);
  unawaited(binder.refreshDescription());
  showModalBottomSheet<void>(
    context: context,
    constraints: modalSheetConstraints(context),
    backgroundColor: colors.bgLayer1,
    isScrollControlled: true,
    builder: (context) =>
        DeviceCapabilitiesSheet(binder: binder, colors: colors),
  );
}

/// 面板本体（StatefulWidget：记录每行「正在申请权限」与提示语）。
class DeviceCapabilitiesSheet extends StatefulWidget {
  const DeviceCapabilitiesSheet({
    super.key,
    required this.binder,
    required this.colors,
  });

  final DeviceToolsBinder binder;
  final DsColors colors;

  @override
  State<DeviceCapabilitiesSheet> createState() =>
      _DeviceCapabilitiesSheetState();
}

class _DeviceCapabilitiesSheetState extends State<DeviceCapabilitiesSheet> {
  final Set<String> _busy = <String>{};
  String? _notice;

  @override
  void initState() {
    super.initState();
    // 未连接时也要能显示模块状态（describe 不依赖桥）。
    unawaited(widget.binder.ensureDescription());
  }

  Future<void> _toggle(DeviceToolModule module, bool value) async {
    if (_busy.contains(module.wire)) return;
    setState(() {
      _busy.add(module.wire);
      _notice = null;
    });
    final ok = await widget.binder.setModuleEnabled(module, value);
    if (!mounted) return;
    setState(() {
      _busy.remove(module.wire);
      if (!ok && value) {
        _notice = L10n.tr('ui-plugins.s90', {'name': _moduleLabels[module]});
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return AnimatedBuilder(
      animation: widget.binder,
      builder: (context, _) {
        final binder = widget.binder;
        final desc = binder.description;
        return SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                DsSpacing.screenPad,
                DsSpacing.blockGap,
                DsSpacing.screenPad,
                DsSpacing.blockGap,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    L10n.tr('ui-plugins.s91'),
                    style: DsTypography.h4.copyWith(color: c.labelPrimary),
                  ),
                  const SizedBox(height: DsSpacing.liGap),
                  Text(
                    '${L10n.tr('ui-plugins.s92')}'
                    '${L10n.tr('ui-plugins.s93')}',
                    style: DsTypography.small.copyWith(color: c.labelSecondary),
                  ),
                  if (!binder.isConnected) ...[
                    const SizedBox(height: DsSpacing.blockGap),
                    _Banner(colors: c, text: L10n.tr('ui-plugins.s94')),
                  ],
                  const SizedBox(height: DsSpacing.blockGap),
                  if (desc == null)
                    Text(
                      L10n.tr('ui-plugins.s95'),
                      style: DsTypography.small.copyWith(
                        color: c.labelTertiary,
                      ),
                    )
                  else if (!desc.supported)
                    _UnsupportedCard(colors: c)
                  else
                    for (final module in DeviceToolModule.values)
                      _ModuleRow(
                        key: ValueKey<String>(module.wire),
                        module: module,
                        moduleState: desc.module(module.wire),
                        enabled: binder.isModuleEnabled(module),
                        busy: _busy.contains(module.wire),
                        colors: c,
                        onToggle: (value) => _toggle(module, value),
                      ),
                  if (_notice != null) ...[
                    const SizedBox(height: DsSpacing.blockGap),
                    Text(
                      _notice!,
                      style: DsTypography.small.copyWith(color: c.danger),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 一行模块：名称 + 说明 + 权限状态 + 开关。
class _ModuleRow extends StatelessWidget {
  const _ModuleRow({
    super.key,
    required this.module,
    required this.moduleState,
    required this.enabled,
    required this.busy,
    required this.colors,
    required this.onToggle,
  });

  final DeviceToolModule module;
  final DeviceNativeModule moduleState;
  final bool enabled;
  final bool busy;
  final DsColors colors;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final available = moduleState.available;
    final canToggle = available && !busy;
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.borderL1)),
      ),
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.liGap),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      _moduleLabels[module] ?? module.wire,
                      style: DsTypography.smallStrong.copyWith(
                        color: c.labelPrimary,
                      ),
                    ),
                    if (!available) ...[
                      const SizedBox(width: DsSpacing.chipPadH),
                      _Chip(text: L10n.tr('ui-plugins.s96'), colors: c),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  _moduleHints[module] ?? '',
                  style: DsTypography.caption.copyWith(color: c.labelTertiary),
                ),
                const SizedBox(height: 2),
                Text(
                  _statusText(moduleState),
                  style: DsTypography.caption.copyWith(
                    color: available ? c.labelSecondary : c.labelTertiary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: DsSpacing.chipPadH),
          Switch(
            value: enabled && available,
            onChanged: canToggle ? onToggle : null,
            activeTrackColor: c.brand,
          ),
        ],
      ),
    );
  }

  String _statusText(DeviceNativeModule mod) {
    if (!mod.available) return L10n.tr('ui-plugins.s97');
    if (mod.granted) return L10n.tr('ui-plugins.s98');
    if (mod.denied) return L10n.tr('ui-plugins.s99');
    if (mod.notDetermined) return L10n.tr('ui-plugins.s100');
    return L10n.tr('ui-plugins.s101', {'status': mod.permission});
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.text, required this.colors});

  final String text;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.chipPadH,
        vertical: 1,
      ),
      decoration: BoxDecoration(
        color: colors.settingsSurface,
        borderRadius: BorderRadius.circular(DsSpacing.chipRadius),
        border: Border.all(color: colors.borderL1),
      ),
      child: Text(
        text,
        style: DsTypography.chipLabel.copyWith(color: colors.labelTertiary),
      ),
    );
  }
}

/// 未连接提示条。
class _Banner extends StatelessWidget {
  const _Banner({required this.colors, required this.text});

  final DsColors colors;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.screenPad,
        vertical: DsSpacing.liGap,
      ),
      decoration: BoxDecoration(
        color: colors.settingsWarnBg,
        borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
      ),
      child: Text(
        text,
        style: DsTypography.caption.copyWith(color: colors.settingsWarnFg),
      ),
    );
  }
}

/// 没有原生通道时的说明卡（鸿蒙 / iOS 未接入 / 桌面）。
class _UnsupportedCard extends StatelessWidget {
  const _UnsupportedCard({required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(DsSpacing.screenPad),
      decoration: BoxDecoration(
        color: colors.settingsSurface,
        borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
        border: Border.all(color: colors.borderL1),
      ),
      child: Text(
        '${L10n.tr('ui-plugins.s102')}'
        '${L10n.tr('ui-plugins.s103')}',
        style: DsTypography.small.copyWith(color: colors.labelSecondary),
      ),
    );
  }
}
