// 输入容器与权限档位弹层（从 composer_widgets.dart 拆出，宪法 §7 单文件
// ≤500 行）。同为 composer.dart 的 part。
part of 'composer.dart';

/// 输入容器（白浮层卡）：单行收起（没有输入）⇄ 双行展开（有文字/待发图）。
/// 几何交给 [_ComposerRows] 补间：收起态是一行胶囊，展开后文字独占第一行，
/// `+`、模型 chip、图片 chip、上下文环、发送键落到第二行。开合只看内容
/// （`controller.text` / `pendingImageNames`），不看焦点——无输入默认收缩单行。
class _ComposerBar extends StatefulWidget {
  const _ComposerBar({
    required this.colors,
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.onKey,
    required this.onChanged,
    required this.permissionLabel,
    required this.permissionActive,
    required this.onPickPermission,
    required this.hasPendingImages,
    required this.canPickImage,
    required this.onPickImage,
    required this.onInsertContent,
    required this.sendState,
    required this.canSend,
    required this.onSend,
    required this.onStop,
    required this.answering,
    required this.streaming,
    this.gateway,
    this.sessionId,
    this.modelLabel,
    this.onPickModel,
    this.showSchedule = false,
    this.onOpenSchedule,
  });

  final DsColors colors;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final FocusOnKeyEventCallback onKey;
  final ValueChanged<String> onChanged;
  final String permissionLabel;
  final bool permissionActive;
  final VoidCallback onPickPermission;

  /// 是否有待发送图片。
  ///
  /// 图片本身画在输入条上方的缩略图带里（`composer_images.dart`）；这里只用
  /// 来判断要不要展开成双行（模型 chip 那一行）。
  final bool hasPendingImages;

  /// 加图/文件夹按钮的可用性（未连接时置灰）。按钮**常驻**，不再随发送键
  /// 三态隐藏——运行中空输入时也要能加图、能 @（2026-11-21 工单 5）。
  final bool canPickImage;
  final VoidCallback? onPickImage;
  final VoidCallback? onInsertContent;

  final _SendKeyState sendState;
  final bool canSend;

  /// 挂着单题提问：hint 说明这段文字会作为答案提交。
  final bool answering;

  /// 是否有回合在跑：决定 hint 是否写「生成中 · 可直接插话」。
  /// （不能再拿 onStop 是否为空判断——onStop 是常驻回调，空闲时也非空。）
  final bool streaming;
  final VoidCallback onSend;
  final VoidCallback? onStop;

  /// 输入条右侧的状态小件要自己按会话拉数据（上下文用量）。
  final GatewayClient? gateway;
  final String? sessionId;

  /// 模型 chip 显示的模型名（由 ChatState 持有；空 = 不显示 chip）。
  final String? modelLabel;

  /// 点模型 chip：上层打开模型选择（null = 不显示 chip）。
  final VoidCallback? onPickModel;

  /// 定时任务入口：输入条右侧的浅黄时钟（会话存在时才为 true）。
  final bool showSchedule;
  final VoidCallback? onOpenSchedule;

  @override
  State<_ComposerBar> createState() => _ComposerBarState();
}

class _ComposerBarState extends State<_ComposerBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _expand = AnimationController(
    vsync: this,
    duration: DsMotion.composerExpand,
  );

  late final Animation<double> _open = CurvedAnimation(
    parent: _expand,
    curve: DsMotion.composerExpandCurve,
  );

  /// 录音/转写中的提示语（由话筒控制器回调，null = 用默认 hint）。
  String? _speechStatus;

  /// 展开态：有文字或有待发图片。空输入一律单行收起。
  bool get _expanded =>
      widget.controller.text.trim().isNotEmpty || widget.hasPendingImages;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncOpen);
    _expand.value = _expanded ? 1 : 0;
  }

  @override
  void didUpdateWidget(covariant _ComposerBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncOpen);
      widget.controller.addListener(_syncOpen);
    }
    _syncOpen();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncOpen);
    _expand.dispose();
    super.dispose();
  }

  /// 内容一变就把开合动画推向目标态；动画未结束时再次触发也只是改方向。
  void _syncOpen() {
    if (!mounted) return;
    if (_expanded) {
      _expand.forward();
    } else {
      _expand.reverse();
    }
  }

  /// 输入框可见行数上限：最多 6 行，且不超过键盘上方可用高度的 2/5
  /// （对照 dsh-go `Composer.linesFor`）。
  int _maxLines(BuildContext context) {
    final media = MediaQuery.of(context);
    final available = media.size.height - media.viewInsets.bottom;
    final line =
        media.textScaler.scale(DsSpacing.composerFontSize) *
        DsSpacing.composerLineHeight;
    if (line <= 0 || available <= 0) return 2;
    return (available * 0.4 / line).floor().clamp(2, 6);
  }

  /// 文字排到展开态整行宽度时的行数（只用来判断要不要「展开编辑」）。
  int _lineCount(BuildContext context) {
    final text = widget.controller.text;
    if (text.isEmpty) return 0;
    final width =
        MediaQuery.sizeOf(context).width -
        2 * DsSpacing.composerMargin -
        2 * DsSpacing.composerKeyGap -
        2 * DsSpacing.composerTextInset;
    if (width <= 0) return 0;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          fontSize: DsSpacing.composerFontSize,
          height: DsSpacing.composerLineHeight,
        ),
      ),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
    )..layout(maxWidth: width);
    return painter.computeLineMetrics().length;
  }

  Widget _field(DsColors c, int maxLines) {
    return Focus(
      onKeyEvent: widget.onKey,
      child: TextField(
        controller: widget.controller,
        focusNode: widget.focusNode,
        enabled: widget.enabled,
        minLines: 1,
        maxLines: maxLines,
        keyboardType: TextInputType.multiline,
        textInputAction: TextInputAction.newline,
        style: DsTypography.base.copyWith(
          fontSize: DsSpacing.composerFontSize,
          height: DsSpacing.composerLineHeight,
          color: c.labelPrimary,
        ),
        cursorColor: c.brand,
        decoration: InputDecoration(
          // dsh-go 文案：空闲「给 DSH 发消息…」，生成中「生成中 · 可直接插话」。
          hintText:
              _speechStatus ??
              (!widget.enabled
                  ? L10n.tr('composer.s48')
                  : widget.answering
                  ? L10n.tr('composer.s49')
                  : widget.streaming
                  ? L10n.tr('composer.s50')
                  : L10n.tr('composer.s51')),
          hintStyle: DsTypography.inputPlaceholder.copyWith(
            color: c.inputHintText,
          ),
          border: InputBorder.none,
          isDense: true,
          contentPadding: EdgeInsets.zero,
        ),
        onChanged: widget.onChanged,
      ),
    );
  }

  /// 展开后的第二行：模型 chip / 待发图片 / 「展开编辑」。
  ///
  /// 收起态由 [_ComposerRows] 整行隐藏；`Spacer` 保证没有左侧内容时右侧键
  /// 仍贴边。图片区用 `Expanded + 横向滚动`，多图/长文件名不会撑破输入条。
  Widget _footer(DsColors c, bool overflows) {
    // 第二行可用宽由 [_RenderComposerRows] 扣掉左右键后给出，窄屏（346dp）
    // 且右侧多出「定时」键时只剩 ~118dp：模型 chip 若仍按 140 上限铺开，
    // 这一行就会溢出 18px（2026-12-12 真机截图里的 OVERFLOWED BY 18 PIXELS）。
    // 所以按实际可用宽再收一次：永远给右侧出口键留位。
    return LayoutBuilder(
      builder: (context, box) {
        final exitWidth = overflows ? _exitKeyWidth : 0.0;
        final chipMax = math.max(
          0.0,
          math.min(
            DsSpacing.composerModelChipMaxWidth,
            box.maxWidth - exitWidth,
          ),
        );
        return Row(
          children: [
            // 模型 chip：固定上限宽度，绝不参与 flex 分配——否则多图和窄屏时
            // 会挤走右侧按钮（工单 2 回归）。
            if (widget.onPickModel != null)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: chipMax),
                child: ComposerModelChip(
                  colors: c,
                  modelLabel: widget.modelLabel,
                  enabled: widget.enabled,
                  onTap: widget.onPickModel!,
                ),
              ),
            // 待发送图片画在输入条上方的缩略图带里（`composer_images.dart`），
            // 第二行只剩模型 chip 与右侧按钮，中间永远是一个撑开的 Spacer。
            const Spacer(),
            // 输入超过可见行数：给一个明确出口，长文可以进全屏编辑。
            if (overflows)
              Padding(
                padding: const EdgeInsets.only(right: 2),
                child: Tooltip(
                  message: L10n.tr('composer.s52'),
                  child: _RoundIconButton(
                    colors: c,
                    filled: false,
                    quietFill: true,
                    icon: Icons.open_in_full,
                    iconSize: 18,
                    onPressed: _openLongEditor,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  /// 展开出口键占的宽（圆键 36 + 右侧 2dp 留白），给 chip 收窄时留位。
  static const double _exitKeyWidth = DsSpacing.composerKeySize + 2;

  /// 话筒状态回调：录音/转写提示语进 hint，触发输入条重建。
  void _onSpeechStatus(String? status) {
    if (!mounted || status == _speechStatus) return;
    setState(() => _speechStatus = status);
  }

  /// 把转写文本插到光标处（替换选区），沿用草稿保存回调并保持焦点。
  void _insertSpeechText(String text) {
    final controller = widget.controller;
    final selection = controller.selection;
    final base = controller.text;
    final start = selection.isValid ? selection.start : base.length;
    final end = selection.isValid ? selection.end : base.length;
    final next = base.replaceRange(start, end, text);
    controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    widget.onChanged(next);
    widget.focusNode.requestFocus();
  }

  /// 收起态在左侧的「+」与「语音」键（语音只在目录/权限可用时出现）。
  Widget _leading(DsColors c) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _RoundIconButton(
          colors: c,
          filled: false,
          quietFill: true,
          icon: Icons.add,
          iconSize: 22,
          onPressed: widget.canPickImage ? widget.onPickImage : null,
        ),
        _ComposerSpeechKeys(
          colors: c,
          gateway: widget.gateway,
          enabled: widget.enabled,
          onInsert: _insertSpeechText,
          onStatusChanged: _onSpeechStatus,
        ),
      ],
    );
  }

  /// 上下文环 + 发送/停止键（两态都贴最右）。
  Widget _trailing(DsColors c) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showSchedule) ...[
          _ComposerScheduleKey(colors: c, onTap: widget.onOpenSchedule),
          const SizedBox(width: DsSpacing.composerButtonGap),
        ],
        ComposerUsageRing(
          colors: c,
          gateway: widget.gateway,
          sessionId: widget.sessionId,
        ),
        const SizedBox(width: DsSpacing.composerButtonGap),
        switch (widget.sendState) {
          _SendKeyState.send || _SendKeyState.disabled => _RoundIconButton(
            colors: c,
            filled: widget.sendState == _SendKeyState.send,
            quietFill: widget.sendState != _SendKeyState.send,
            icon: widget.sendState == _SendKeyState.send
                ? Icons.arrow_upward
                : Icons.graphic_eq,
            iconSize: widget.sendState == _SendKeyState.send ? 20 : 22,
            onPressed: widget.canSend ? widget.onSend : null,
          ),
          _SendKeyState.stop => _RoundIconButton(
            colors: c,
            filled: true,
            icon: Icons.stop,
            iconSize: 18,
            onPressed: widget.enabled ? widget.onStop : null,
          ),
        },
      ],
    );
  }

  /// 打开全屏长文编辑，回来把文字写回同一个 controller（继续走草稿保存）。
  Future<void> _openLongEditor() async {
    final text = await showComposerLongEditor(
      context,
      initial: widget.controller.text,
      colors: widget.colors,
    );
    if (!mounted || text == null) return;
    if (text != widget.controller.text) {
      widget.controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      widget.onChanged(text);
    }
    widget.focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final overflows = _lineCount(context) > _maxLines(context);
    return AnimatedBuilder(
      animation: _open,
      builder: (context, child) {
        final t = _open.value;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: c.inputFill,
            // dsh-go：单行 28（胶囊）/ 展开 20，开合时补间过去。
            borderRadius: BorderRadius.circular(
              ui.lerpDouble(
                DsSpacing.composerRadius,
                DsSpacing.composerRadiusOpen,
                t,
              )!,
            ),
            boxShadow: [
              BoxShadow(
                color: c.shadow,
                blurRadius: 12,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: child,
        );
      },
      child: Padding(
        // dsh-go composer.dart:601-604：左 18（无 leading 时）/6，上右下各 6。
        padding: const EdgeInsets.all(DsSpacing.composerKeyGap),
        child: _ComposerRows(
          open: _open,
          children: [
            _field(c, _maxLines(context)),
            _leading(c),
            // 收起态整行隐藏；展开过半才淡入（Interval 与 dsh-go 一致）。
            FadeTransition(
              opacity: _open.drive(CurveTween(curve: const Interval(0.45, 1))),
              child: _footer(c, overflows),
            ),
            _trailing(c),
          ],
        ),
      ),
    );
  }
}

/// 「切换到完全权限」二次确认弹窗（权限档位 needsConfirm 时）。
Future<bool?> confirmFullPermission(BuildContext context, DsColors c) {
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: c.settingsSurface,
      title: Text(L10n.tr('composer.s53')),
      content: Text(L10n.tr('composer.s54')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(L10n.tr('composer.s55')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(L10n.tr('composer.s18')),
        ),
      ],
    ),
  );
}

/// 输入条右侧的定时任务入口：浅黄小时钟，和上下文环同排。
class _ComposerScheduleKey extends StatelessWidget {
  const _ComposerScheduleKey({required this.colors, this.onTap});

  final DsColors colors;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Semantics(
      button: true,
      label: L10n.tr('composer.s56'),
      excludeSemantics: true,
      child: Material(
        color: c.chatStatusWarn.withValues(alpha: DsSpacing.statusTintAlpha),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: DsSpacing.composerScheduleSize,
            height: DsSpacing.composerScheduleSize,
            child: Icon(
              Icons.schedule_outlined,
              size: DsSpacing.chipIconSize,
              color: c.chatStatusWarn,
            ),
          ),
        ),
      ),
    );
  }
}
