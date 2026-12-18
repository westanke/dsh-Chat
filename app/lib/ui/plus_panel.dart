/// 「+」附件面板（对齐 dsh-Go `app/lib/ui/chat/widgets/plus_panel.dart`）。
///
/// 只列本仓**真能跑**的格子，宁缺勿假：
/// - `相册` → 系统相册选图，复用输入条原来的 `DshPlatform.pickImage` 通路；
/// - `文件` → 「选择项目中的内容」，复用输入条的 `@` 提及插入；
/// - dsh-Go 的 `拍照`（本仓原生通道只有 `pickImage`，没有相机 Intent）、
///   `生成`、`语音通话` 没有对应能力，一律不放；
/// - `手机操控 · 确认方式` 是 dsh-Go 的原生 `setPolicies`，本仓没有，整块不放。
///
/// 分组卡片：
/// - `本对话`：`模型` + `模式` + `权限`（叠一层既有档位 sheet）+
///   `智能体团队动作`（会话级 team-mode 开关）+ `计划模式`（`/plan` / `/plan off`）。
///
/// 「模型」「模式」「权限」「计划模式」四行在没有会话时也能点：协议层没有
/// 「建会话时带模型 / 权限」的帧，客户端走「先选 → 建会话 → 补应用」
/// （见 chat_setup_draft.dart）；模式（Agent 预设）随 `session-create` 的
/// `agentPreset` 字段下发；计划模式是命令帧，建会话后补发一次 `/plan`。
library;

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';
import '../design/l10n.dart';
import 'window_class.dart';

/// 「计划模式」开关的上次口径：本仓 ChatState 还没折叠 `plan/mode` 投影（只有
/// `currentPermission`），读不回服务端当前档位，所以面板记「本会话最近一次发出的
/// 命令」；命令（`/plan` / `/plan off`）才是唯一真源，结果以命令卡 ✓/✗ 为准。
/// 换会话即作废（只留一条，不按会话攒表）。
String? _planMemoSession;
bool _planMemoValue = false;

/// 宫格里被点中的格子：面板关掉后由调用方落到真实动作上。
enum PlusAction {
  /// 系统相册选图。
  album,

  /// 选择项目中的内容（`@` 提及）。
  files,
}

/// 弹出附件面板。返回用户点中的格子；直接关掉返回 null。
///
/// [onPickPermission] 与 [onPlanChanged] 在面板内部即时生效（与 dsh-Go 一致：
/// 权限行叠一层档位 sheet、计划模式行当场发命令），不关闭面板。
/// [onPickModel] / [onPickPreset] 同理：叠一层选择面板，换完回到本面板。
///
/// 「计划模式」开关**总是可点**：有会话时当场发 `/plan` / `/plan off`；没有
/// 会话时 `/plan` 发不出去（命令帧要会话号），[onPlanChanged] 把选择交给上层
/// 存草稿，建会话后补发（见 chat_setup_draft.dart）。
Future<PlusAction?> showPlusPanel(
  BuildContext context, {
  required DsColors colors,
  required String? sessionId,
  required String Function() permissionLabel,
  required Future<void> Function() onPickPermission,
  required ValueChanged<bool> onPlanChanged,
  String? modelLabel,
  String? presetLabel,
  Future<void> Function()? onPickModel,
  Future<void> Function()? onPickPreset,
  bool planOn = false,
  bool? teamModeOn,
  ValueChanged<bool>? onTeamModeChanged,
}) {
  return showModalBottomSheet<PlusAction>(
    context: context,
    constraints: modalSheetConstraints(context),
    backgroundColor: colors.bgLayer1,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(DsSpacing.settingsCardRadius),
      ),
    ),
    builder: (sheetContext) => _PlusPanelBody(
      colors: colors,
      sessionId: sessionId,
      permissionLabel: permissionLabel,
      onPickPermission: onPickPermission,
      onPlanChanged: onPlanChanged,
      modelLabel: modelLabel ?? L10n.tr('composer.s31'),
      presetLabel: presetLabel,
      onPickModel: onPickModel,
      onPickPreset: onPickPreset,
      planOn: planOn,
      teamModeOn: teamModeOn,
      onTeamModeChanged: onTeamModeChanged,
    ),
  );
}

class _PlusPanelBody extends StatefulWidget {
  const _PlusPanelBody({
    required this.colors,
    required this.sessionId,
    required this.permissionLabel,
    required this.onPickPermission,
    required this.onPlanChanged,
    required this.modelLabel,
    required this.presetLabel,
    required this.onPickModel,
    required this.onPickPreset,
    required this.planOn,
    required this.teamModeOn,
    required this.onTeamModeChanged,
  });

  final DsColors colors;
  final String? sessionId;
  final String Function() permissionLabel;
  final Future<void> Function() onPickPermission;
  final ValueChanged<bool> onPlanChanged;

  /// 模型行右侧显示的模型名（没有会话时显示待应用的那个）。
  final String modelLabel;

  /// 模式行右侧显示的模式名（没有会话时显示待应用的那个）。
  final String? presetLabel;

  /// 点「模型」行（叠一层模型选择面板）。
  final Future<void> Function()? onPickModel;

  /// 点「模式」行（叠一层模式选择面板）。
  final Future<void> Function()? onPickPreset;

  /// 「计划模式」开关的初值（没有会话时：待应用的那个；有会话时：上次口径）。
  final bool planOn;

  /// 「智能体团队动作」开关：null = 本桥不支持（整行不显示）。
  final bool? teamModeOn;

  /// 「智能体团队动作」切换回调（面板不关，当场发帧/存草稿）。
  final ValueChanged<bool>? onTeamModeChanged;

  @override
  State<_PlusPanelBody> createState() => _PlusPanelBodyState();
}

class _PlusPanelBodyState extends State<_PlusPanelBody> {
  /// 开关初值：没有会话时用上层给的待应用值（planOn）；有会话时用本会话
  /// 最近一次发出的命令口径（_planMemoValue）。
  late bool _plan = widget.sessionId == null
      ? widget.planOn
      : _planMemoValue && _planMemoSession == widget.sessionId;

  /// 团队动作开关：初值由上层按「有会话=服务端 enabled / 无会话=草稿」算出，
  /// null = 桥不支持（不显示该行）。切换后本地即时更新，真值以回调结果为准。
  late bool _teamMode = widget.teamModeOn ?? false;

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _handle(c),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                DsPlusPanel.side,
                DsPlusPanel.tilesTop,
                DsPlusPanel.side,
                0,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _PlusTile(
                      colors: c,
                      icon: Icons.photo_library_outlined,
                      label: L10n.tr('composer.s32'),
                      background: c.plusAlbumBg,
                      foreground: c.plusAlbumFg,
                      onTap: () => Navigator.of(context).pop(PlusAction.album),
                    ),
                  ),
                  const SizedBox(width: DsPlusPanel.gap),
                  Expanded(
                    child: _PlusTile(
                      colors: c,
                      icon: Icons.folder_open_outlined,
                      label: L10n.tr('composer.s33'),
                      background: c.plusFilesBg,
                      foreground: c.plusFilesFg,
                      onTap: () => Navigator.of(context).pop(PlusAction.files),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: DsPlusPanel.cardGap),
            _card(c, L10n.tr('composer.s34'), [
              if (widget.onPickModel != null)
                _PlusRow(
                  colors: c,
                  title: L10n.tr('composer.s35'),
                  value: widget.modelLabel,
                  // 叠一层模型选择面板：换完回到面板，重读当前模型（面板不关）。
                  onTap: () async {
                    await widget.onPickModel!();
                    if (mounted) setState(() {});
                  },
                ),
              if (widget.onPickPreset != null)
                _PlusRow(
                  colors: c,
                  title: L10n.tr('composer.s36'),
                  value: widget.presetLabel ?? L10n.tr('composer.s31'),
                  // 叠一层模式选择面板：换完回到面板（面板不关）。
                  onTap: () async {
                    await widget.onPickPreset!();
                    if (mounted) setState(() {});
                  },
                ),
              _PlusRow(
                colors: c,
                title: L10n.tr('composer.s37'),
                value: widget.permissionLabel(),
                // 叠一层档位 sheet：换完回到面板，重读当前档位（面板不关）。
                onTap: () async {
                  await widget.onPickPermission();
                  if (mounted) setState(() {});
                },
              ),
              if (widget.teamModeOn != null)
                _PlusSwitchRow(
                  colors: c,
                  title: L10n.tr('composer.s76'),
                  value: _teamMode,
                  onChanged: (next) {
                    setState(() => _teamMode = next);
                    widget.onTeamModeChanged?.call(next);
                  },
                ),
              _PlusSwitchRow(
                colors: c,
                title: L10n.tr('composer.s38'),
                value: _plan,
                onChanged: (next) {
                  setState(() {
                    _plan = next;
                    _planMemoSession = widget.sessionId;
                    _planMemoValue = next;
                  });
                  widget.onPlanChanged(next);
                },
              ),
            ]),
            const SizedBox(height: DsPlusPanel.bottomPad),
          ],
        ),
      ),
    );
  }

  /// 顶部拖拽把手（纯装饰；sheet 本身已可下拉关闭）。
  Widget _handle(DsColors c) {
    return Padding(
      padding: const EdgeInsets.only(
        top: DsPlusPanel.handleTop,
        bottom: DsPlusPanel.handleBottom,
      ),
      child: Center(
        child: Container(
          width: DsPlusPanel.handleWidth,
          height: DsPlusPanel.handleHeight,
          decoration: BoxDecoration(
            color: c.borderL2,
            borderRadius: BorderRadius.circular(DsPlusPanel.handleHeight / 2),
          ),
        ),
      ),
    );
  }

  /// 分组卡片：小标题 + 圆角卡片（同设置页分区观感）。
  Widget _card(DsColors c, String title, List<Widget> rows) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsPlusPanel.side),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(
              left: DsPlusPanel.cardTitlePadH,
              bottom: DsPlusPanel.cardTitleGap,
            ),
            child: Text(
              title,
              style: DsTypography.smallStrong.copyWith(color: c.labelSecondary),
            ),
          ),
          Material(
            color: c.settingsSurface,
            borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ),
        ],
      ),
    );
  }
}

/// 宫格单格：彩色圆角方块 + 图标 + 下方文字（dsh-Go `PlusTile`）。
class _PlusTile extends StatelessWidget {
  const _PlusTile({
    required this.colors,
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
    required this.onTap,
  });

  final DsColors colors;
  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(DsPlusPanel.tileRadius),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: DsPlusPanel.tilePadV),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: DsPlusPanel.tileSize,
                height: DsPlusPanel.tileSize,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(DsPlusPanel.tileRadius),
                ),
                child: Icon(
                  icon,
                  size: DsPlusPanel.tileIconSize,
                  color: foreground,
                ),
              ),
              const SizedBox(height: DsPlusPanel.tileLabelGap),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DsTypography.small.copyWith(
                  color: colors.labelSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 卡片里的一行：标题 + 右侧取值 + ›。
class _PlusRow extends StatelessWidget {
  const _PlusRow({
    required this.colors,
    required this.title,
    required this.value,
    required this.onTap,
  });

  final DsColors colors;
  final String title;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: DsSpacing.settingsRowMinHeight,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.settingsCardPadH,
          ),
          child: Row(
            children: [
              Text(
                title,
                style: DsTypography.base.copyWith(color: c.labelPrimary),
              ),
              const SizedBox(width: DsPlusPanel.rowGap),
              Expanded(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: DsTypography.small.copyWith(color: c.labelTertiary),
                ),
              ),
              Icon(
                Icons.chevron_right,
                size: DsPlusPanel.chevronSize,
                color: c.labelTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 卡片里的开关行：整行可点（点标题也切），开关本身也可点。
class _PlusSwitchRow extends StatelessWidget {
  const _PlusSwitchRow({
    required this.colors,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final DsColors colors;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return MergeSemantics(
      child: InkWell(
        onTap: () => onChanged(!value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: DsSpacing.settingsRowMinHeight,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.settingsCardPadH,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: DsTypography.base.copyWith(color: c.labelPrimary),
                  ),
                ),
                Switch(
                  value: value,
                  onChanged: onChanged,
                  activeThumbColor: c.brand,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
