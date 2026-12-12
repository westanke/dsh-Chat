/// 思考行：形态照 dsh-go 会话页的思考行（thinking_pill.dart + stream_row.dart）。
///
/// 三种样子：
/// - 思考中：图形列里一枚呼吸的光点环，标签「思考中」有一道来回扫的亮光，
///   下面跟着一个三行高的实时窗口——正在写的话写满一行就匀速往上滑一行，
///   窗口高度从头到尾不变，列表不会跟着思考变长而抖。
/// - 正文开始后：收成一行摘要，只留思考的第一行。
/// - 轮结束：同上，点一下展开全文（Markdown），再点收回。
///
/// 颜色仍用本仓的 brand 配方，图形自绘（见 chat_thinking_glyph.dart）；
/// 结构与尺寸依据见 docs/design-tokens.md §4.13。

library;

import 'package:material_ui/material_ui.dart';

import '../design/l10n.dart';
import '../bridge/cot_translation.dart';
import '../design/tokens.dart';
import 'chat_sticky_collapse.dart';
import 'chat_thinking_glyph.dart';
import 'md_view.dart';
import 'reasoning_text.dart';
import 'translate_block.dart';

/// 思考行。
///
/// [streaming] 表示思考文本还在流式输出；[answerStarted] 表示助手正文已经
/// 开始输出（= 思考阶段结束，实时窗口收成一行摘要）。
class ThinkingRow extends StatefulWidget {
  const ThinkingRow({
    super.key,
    required this.text,
    required this.colors,
    this.streaming = false,
    this.answerStarted = false,
    this.showPreview = true,
    this.stickyState,
    this.stickyKey,
    this.translator,
    this.sessionId,
  });

  /// 思考原文（可能还包着 `<signature>`，显示前会剥掉）。
  final String text;

  final DsColors colors;

  /// 思考文本仍在流式输出。
  final bool streaming;

  /// 助手正文已开始输出。
  final bool answerStarted;

  /// 结束后是否留一行首行摘要。
  final bool showPreview;

  /// 粘性收起条的状态宿主（给了就把展开的思考接入顶栏快捷收起）。
  final StickyCollapseState? stickyState;

  /// 粘性收起条的块标识（与 stickyState 配套）。
  final String? stickyKey;

  /// 翻译器（null = 不出「译」按钮）。
  ///
  /// 由调用方按 [CotTranslator.supported] 决定给不给：能力位 + 两个端点都在目录里
  /// 才算数。思考行自己不做能力判定 —— 那是连接层的事。
  final CotTranslator? translator;

  /// 当前会话 id（付费翻译源要它算账；匿名源不需要）。
  final String? sessionId;

  @override
  State<ThinkingRow> createState() => _ThinkingRowState();
}

class _ThinkingRowState extends State<ThinkingRow> {
  late bool _expanded = false;

  /// 思考进行中：还在写，正文还没出来。
  bool get _active => widget.streaming && !widget.answerStarted;

  /// 展开区可见：思考中永远有实时窗口（或用户展开的全文），结束后看用户。
  bool get _open => _active || _expanded;

  /// 粘性接线：展开时跟踪该块（旧的解除锁定但保持展开）。
  StickyCollapseWiring? _stickyWiring(String title) {
    final st = widget.stickyState;
    final key = widget.stickyKey;
    if (st == null || key == null) return null;
    return StickyCollapseWiring(
      state: st,
      blockKey: key,
      onCollapse: () {
        if (!mounted) return;
        setState(() => _expanded = false);
      },
      // 只有用户手动展开的全文才算「可收起」（思考中的实时窗口无法手动收起）。
      isExpanded: () => _expanded,
    );
  }

  @override
  void didUpdateWidget(ThinkingRow old) {
    super.didUpdateWidget(old);
    // 一轮结束：过程收回摘要，手动展开的全文不留在外面。
    if (old.streaming && !widget.streaming) _expanded = false;
  }

  /// 展开的思考全文外面套一层「译」（能力可用时才套）。
  ///
  /// 包的是**已剥签名**的正文（`reasoningTextOf`），不是带 `<signature>` 的原文 ——
  /// 签名块是内核加密产物，翻它没有意义，还会撑爆单条上限。
  Widget _withTranslation(Widget child, String body) {
    final t = widget.translator;
    if (t == null || !shouldOfferTranslation(body)) return child;
    return DsTranslateBlock(
      translator: t,
      text: body,
      colors: widget.colors,
      sessionId: widget.sessionId,
      compact: true,
      // 胶囊放正文上方：思考全文动辄几千像素，放底下等于「找不到」
      // （2026-12-12 用户反馈「我还想看思考的翻译」）。
      chipLeading: true,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (reasoningHidden(widget.text)) return const SizedBox.shrink();
    final c = widget.colors;
    final body = widget.text.trim().isEmpty ? '' : reasoningTextOf(widget.text);
    final summary = reasoningSummaryOf(widget.text, running: widget.streaming);
    // 思考中或展开时不留行内摘要：位置让给实时窗口或全文。
    final showPreview = !_open && summary.isNotEmpty && widget.showPreview;

    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpacing.thinkHMargin),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Lead(active: _active, colors: c),
              const SizedBox(width: DsSpacing.thinkColumnGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Builder(
                      builder: (context) {
                        final header = _Header(
                          active: _active,
                          colors: c,
                          preview: showPreview ? summary : '',
                          expanded: _expanded,
                          onTap: () {
                            final opening = !_expanded;
                            setState(() => _expanded = !_expanded);
                            final wiring = _stickyWiring(summary);
                            if (opening && wiring != null) {
                              widget.stickyState!.trackStickyBlock(
                                wiring.blockKey,
                              );
                            }
                          },
                        );
                        final wiring = _stickyWiring(summary);
                        if (wiring == null) return header;
                        return wiring.wrapHeader(
                          title: summary.isEmpty
                              ? L10n.tr('chatui.s24')
                              : summary,
                          child: header,
                        );
                      },
                    ),
                    if (_open)
                      KeyedSubtree(
                        // 展开体的定位键：粘性条收起时要量它的高度补偿滚动。
                        key:
                            widget.stickyState == null ||
                                widget.stickyKey == null
                            ? null
                            : widget.stickyState!.stickyBodyKey(
                                widget.stickyKey!,
                              ),
                        child: _Thread(
                          colors: c,
                          child: Padding(
                            padding: const EdgeInsets.only(
                              top: DsSpacing.thinkBodyPadTop,
                              bottom: DsSpacing.thinkBodyPadBottom,
                            ),
                            child: _expanded
                                ? _withTranslation(
                                    DsMarkdownView(
                                      text: body,
                                      colors: c,
                                      small: true,
                                    ),
                                    body,
                                  )
                                : _LiveWindow(
                                    text: body,
                                    style: DsTypography.codeBlockLabel.copyWith(
                                      color: c.labelTertiary,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 图形列：思考中是呼吸的光点环，停下来是一枚原子。
class _Lead extends StatelessWidget {
  const _Lead({required this.active, required this.colors});

  final bool active;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: DsSpacing.thinkLeadWidth,
      height: DsSpacing.thinkLeadWidth,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.thinkGlyphBg,
          borderRadius: BorderRadius.circular(DsSpacing.thinkLeadWidth * 0.32),
        ),
        child: Center(
          child: active
              ? ThinkingOrb(color: colors.brand)
              : ThinkAtom(color: colors.brand),
        ),
      ),
    );
  }
}

/// 标题行：标签 +（收起时）首行摘要 + 展开箭头。
class _Header extends StatelessWidget {
  const _Header({
    required this.active,
    required this.colors,
    required this.preview,
    required this.expanded,
    required this.onTap,
  });

  final bool active;
  final DsColors colors;
  final String preview;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: DsSpacing.thinkRowHeight,
        child: Row(
          children: [
            _SweepLabel(
              text: active ? L10n.tr('chatui.s25') : L10n.tr('chatui.s24'),
              active: active,
              style: DsTypography.small.copyWith(color: c.labelSecondary),
              muted: c.labelTertiary,
              bright: c.labelPrimary,
            ),
            if (preview.isNotEmpty) ...[
              Container(
                width: DsSpacing.sepDot,
                height: DsSpacing.sepDot,
                margin: const EdgeInsets.symmetric(
                  horizontal: DsSpacing.sepGap,
                ),
                decoration: BoxDecoration(
                  color: c.labelTertiary,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
              Expanded(
                child: _FadedPreview(text: preview, colors: c),
              ),
            ] else
              const Spacer(),
            Icon(
              expanded ? Icons.expand_less : Icons.expand_more,
              size: 16,
              color: c.labelTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

/// 首行摘要：右端渐隐，长句不会硬生生切在字上。
class _FadedPreview extends StatelessWidget {
  const _FadedPreview({required this.text, required this.colors});

  final String text;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) {
        final fade = ((rect.width - 40) / rect.width).clamp(0.0, 1.0);
        return LinearGradient(
          colors: [
            colors.labelTertiary,
            colors.labelTertiary.withValues(alpha: 0),
          ],
          stops: [fade, 1],
        ).createShader(rect);
      },
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: DsTypography.codeBlockLabel.copyWith(
          color: colors.labelTertiary,
        ),
      ),
    );
  }
}

/// 标签：思考中时有一道亮光来回扫过，其余时间是静的。
class _SweepLabel extends StatefulWidget {
  const _SweepLabel({
    required this.text,
    required this.active,
    required this.style,
    required this.muted,
    required this.bright,
  });

  final String text;
  final bool active;
  final TextStyle style;
  final Color muted;
  final Color bright;

  @override
  State<_SweepLabel> createState() => _SweepLabelState();
}

class _SweepLabelState extends State<_SweepLabel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: DsMotion.thinkingSweepPeriod,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_SweepLabel old) {
    super.didUpdateWidget(old);
    if (widget.active != old.active) _sync();
  }

  /// 扫光的开关跟着 active 走；系统关了动画就停着。
  void _sync() {
    final run = widget.active && !MediaQuery.disableAnimationsOf(context);
    if (run) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 亮光在周期里的位置：先等一会儿（lead），再扫一遍（sweep），然后歇到下一轮。
  /// 返回 null 表示此刻不亮。
  double? _sweepValue() {
    if (!widget.active) return null;
    final elapsed =
        _controller.value * DsMotion.thinkingSweepPeriod.inMilliseconds;
    final lead = DsMotion.thinkingSweepLead.inMilliseconds;
    final sweep = DsMotion.thinkingSweep.inMilliseconds;
    if (elapsed < lead) return null;
    final t = (elapsed - lead) / sweep;
    if (t >= 1) return null;
    return t;
  }

  @override
  Widget build(BuildContext context) {
    final label = Text(widget.text, style: widget.style);
    if (!widget.active) return label;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final value = _sweepValue();
          if (value == null) return child!;
          return ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (rect) =>
                LinearGradient(
                  colors: [widget.muted, widget.bright, widget.muted],
                ).createShader(
                  Rect.fromLTWH(
                    (2 * value - 1) * rect.width,
                    0,
                    rect.width,
                    rect.height,
                  ),
                ),
            child: child,
          );
        },
        child: label,
      ),
    );
  }
}

/// 展开区：一条 1px 细线走图形列的中线，正文吃满文字列宽。
///
/// 正文不再额外缩进 32（那个缩进在宽屏下让思考块比正文窄一截，用户
/// 2026-12-10 反馈「思考要按页面宽度比例、不要固定值」）：外层 Row 的
/// 图形列 + 间距已经把正文推到文字列，竖线于是画到负 x —— 它落在图形列的
/// 中线上，与标题图标对齐。
class _Thread extends StatelessWidget {
  const _Thread({required this.colors, required this.child});

  final DsColors colors;
  final Widget child;

  /// 竖线的局部 x：本盒子从文字列开始，图形列中线在它左边一整个缩进处。
  double get _railX => DsSpacing.thinkLeadWidth / 2 - DsSpacing.thinkBodyIndent;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _RailPainter(colors.borderL2, x: _railX),
      child: child,
    );
  }
}

class _RailPainter extends CustomPainter {
  const _RailPainter(this.color, {required this.x});

  final Color color;
  final double x;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawLine(
      Offset(x, 4),
      Offset(x, size.height - 4),
      Paint()
        ..color = color
        ..strokeWidth = DsSpacing.thinkRailWidth
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RailPainter old) => old.color != color || old.x != x;
}

/// 实时窗口：最多三行，写满一行匀速往上滑一行，高度不变。
class _LiveWindow extends StatelessWidget {
  const _LiveWindow({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final shown = thinkingTickerText(text);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final scaler = MediaQuery.textScalerOf(context);
        final painter = TextPainter(
          text: TextSpan(text: shown, style: style),
          textDirection: Directionality.of(context),
          textScaler: scaler,
        )..layout(maxWidth: width);
        final textHeight = painter.height;
        painter.dispose();
        final lineHeight =
            scaler.scale(style.fontSize ?? 13) * (style.height ?? 1.3);
        final window = lineHeight * DsSpacing.thinkTickerRows;
        final shift = (textHeight - window).clamp(0.0, double.infinity);
        return SizedBox(
          width: width,
          height: window,
          child: ClipRect(
            child: AnimatedContainer(
              duration: DsMotion.thinkingTicker,
              curve: Curves.linear,
              transform: Matrix4.translationValues(0, -shift, 0),
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minHeight: 0,
                maxHeight: double.infinity,
                child: SizedBox(
                  width: width,
                  child: Text(shown, style: style),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 实时窗口里显示的文字：掐掉尾部的空行和加粗标记。
///
/// 只留尾部一段，长文本不会把布局拖慢。
String thinkingTickerText(String text) {
  var out = text.trimRight();
  if (out.length > _tickerChars) {
    out = out.substring(out.length - _tickerChars);
  }
  out = out.replaceAll('**', '');
  out = out.replaceAll(_blankRun, '\n');
  return out.trimLeft();
}

/// 实时窗口保留的字符数。
const int _tickerChars = 2000;

/// 连续空行压成一行。
final RegExp _blankRun = RegExp(r'\n[ \t]*(\n[ \t]*)+');
