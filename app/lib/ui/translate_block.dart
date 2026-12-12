/// 思考 / 回复段落的**按需翻译**按钮（`cotTranslation/*`，issue #33）。
///
/// 形态：一行小字「译」，点开后在原文下方追加一段译文，再点一次收回。
/// 只做「显示」—— 译文**不写回**会话，不改历史、不改模型上下文（内核那边翻译也只写
/// `plugin:translator/*` 记录，主对话事件一动不动）。
///
/// ## 为什么是按钮而不是自动翻译
///
/// 思考流往往很长，且大部分段落用户根本不看。全量自动翻 = 每段都走一次网络，
/// 还平白多出一屏「和原文并排的译文」。官方 App 也是按需触发。
///
/// ## 谁负责决定「出不出这个按钮」
///
/// 调用方先问 [CotTranslator.supported]（能力位 + 两个端点都在目录里）。本组件
/// 不做能力判定 —— 但会兜住「能力在中途消失」（重连换了主机）的情况：那种时候
/// 点下去只会得到一句「这台主机没有开启翻译」，而不是崩溃。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/cot_translation.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';

/// 一段可翻译文本的展示组件：原文由 [child] 渲染，译文追加在它下面。
///
/// 不持有原文 —— [text] 只是发给内核的那份纯文本（可能与 [child] 渲染的
/// Markdown 不同：思考行要剥 `<signature>`，正文行要取未格式化的原串）。
class DsTranslateBlock extends StatefulWidget {
  const DsTranslateBlock({
    super.key,
    required this.translator,
    required this.text,
    required this.colors,
    required this.child,
    this.sessionId,
    this.compact = false,
    this.label,
    this.chipLeading = false,
  });

  final CotTranslator translator;

  /// 发给内核的纯文本（已剥签名、已 trim）。
  final String text;

  final DsColors colors;

  /// 原文渲染（Markdown / 纯文本都行）。
  final Widget child;

  /// 付费 provider 需要；匿名 provider 可空。
  final String? sessionId;

  /// 思考行用紧凑样式（字号小一号、按钮更淡）。
  final bool compact;

  final String? label;

  /// 胶囊放**原文上方**（原文很长时胶囊会沉到底部、找不着 —— 2026-12-12 用户
  /// 反馈「我还想看思考的翻译」）。开启后译文也紧贴胶囊渲染在原文之前，
  /// 点完不用再往下翻。
  final bool chipLeading;

  @override
  State<DsTranslateBlock> createState() => _DsTranslateBlockState();
}

class _DsTranslateBlockState extends State<DsTranslateBlock> {
  /// 译文（null = 还没翻 / 已收起）。
  String? _translated;

  /// 正在翻。
  bool _busy = false;

  /// 失败原因（显示在按钮下面一行）。
  String? _error;

  /// 展开状态：有译文且用户没收回。
  bool get _expanded => _translated != null;

  Future<void> _toggle() async {
    if (_busy) return;
    if (_expanded) {
      // 收回不丢缓存：翻译器那边按文本缓存着，再点开是瞬时的。
      setState(() => _translated = null);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await widget.translator.translate(
      widget.text,
      sessionId: widget.sessionId,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result.ok) {
        _translated = result.text;
      } else {
        _error = result.reason;
      }
    });
  }

  @override
  void didUpdateWidget(DsTranslateBlock old) {
    super.didUpdateWidget(old);
    // 文本换了（流式追加 / 换了消息）：旧译文作废，收起回原文。
    if (old.text != widget.text) {
      _translated = null;
      _error = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final labelStyle =
        (widget.compact ? DsTypography.codeBlockLabel : DsTypography.small)
            .copyWith(color: c.labelTertiary);

    final chip = Padding(
      padding: EdgeInsets.only(
        top: widget.chipLeading ? 0 : DsSpacing.thinkBodyPadTop,
        bottom: widget.chipLeading ? DsSpacing.thinkBodyPadTop : 0,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DsTranslateChip(
            label: widget.label ?? L10n.tr('chatrender.s170'),
            busy: _busy,
            expanded: _expanded,
            style: labelStyle,
            colors: c,
            onTap: _toggle,
          ),
          if (_error != null) ...[
            const SizedBox(width: DsSpacing.sepGap),
            Flexible(
              child: Text(
                _error!,
                style: DsTypography.codeBlockLabel.copyWith(
                  color: c.labelTertiary,
                ),
              ),
            ),
          ],
        ],
      ),
    );

    final translated = _translated == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: DsSpacing.thinkBodyPadTop),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpacing.codeBlockPadH,
                vertical: DsSpacing.codeBlockPadV,
              ),
              decoration: BoxDecoration(
                color: c.bgOverlay,
                borderRadius: BorderRadius.circular(DsSpacing.inlineCodeRadius),
              ),
              child: SelectableText(
                _translated!,
                style:
                    (widget.compact
                            ? DsTypography.codeBlockLabel
                            : DsTypography.base)
                        .copyWith(color: c.labelPrimary),
              ),
            ),
          );

    // 槽位固定（占位用 SizedBox.shrink + ValueKey）：一旦按条件增删子项，
    // 下面 markdown 里的 `_IncrementalMdView`/`BidiText` 会在重建时被框架
    // retake（同一个 GlobalKey 在一个 child list 里出现两次），真机直接红屏
    // 「A GlobalKey was used multiple times inside one widget's child list」
    // （2026-12-13 00:15 鸿蒙复现）。子项顺序与数量必须恒定。
    Widget slot(String key, Widget? child) =>
        KeyedSubtree(key: ValueKey<String>(key), child: child ?? const SizedBox.shrink());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        slot('t.chipTop', widget.chipLeading ? chip : null),
        slot(
          't.translatedTop',
          widget.chipLeading ? translated : null,
        ),
        slot('t.body', widget.child),
        slot(
          't.chipBottom',
          widget.chipLeading ? null : chip,
        ),
        slot(
          't.translatedBottom',
          widget.chipLeading ? null : translated,
        ),
      ],
    );
  }
}

/// 「译」小胶囊：忙时转圈，展开时高亮。
///
/// 公开是为了能塞进正文流（挂在 AI 角标右边，见 [DsTranslatedBody]）——
/// 它自己不发请求，只把点击交回给持有状态的容器。
class DsTranslateChip extends StatelessWidget {
  const DsTranslateChip({
    super.key,
    required this.label,
    required this.busy,
    required this.expanded,
    required this.style,
    required this.colors,
    required this.onTap,
  });

  final String label;
  final bool busy;
  final bool expanded;
  final TextStyle style;
  final DsColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: busy ? null : onTap,
      borderRadius: BorderRadius.circular(DsSpacing.inlineCodeRadius),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.inlineCodePadH,
          vertical: 2,
        ),
        decoration: BoxDecoration(
          color: expanded ? colors.bgOverlay : null,
          borderRadius: BorderRadius.circular(DsSpacing.inlineCodeRadius),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              SizedBox(
                width: 10,
                height: 10,
                child: CircularProgressIndicator(
                  strokeWidth: 1.5,
                  color: colors.labelTertiary,
                ),
              )
            else
              Icon(Icons.translate, size: 13, color: colors.labelTertiary),
            const SizedBox(width: 4),
            Text(label, style: style),
          ],
        ),
      ),
    );
  }
}

/// 判断「这段值不值得翻译」：纯空白 / 太短（一个词）不值得出按钮。
///
/// 判据用 rune 数：中文一个字也算一个，英文一个词（如 `ok`）不该翻。
bool shouldOfferTranslation(String text, {int minChars = 8}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return false;
  return trimmed.runes.length >= minChars;
}

/// 正文 + **行内**「译」胶囊：胶囊挂在「AI」角标右边同一行。
///
/// 为什么不用 [DsTranslateBlock]：思考块是「正文 + 下方一栏胶囊」，正文是一整段
/// 控件；回复正文是 Markdown 流，胶囊得进流里（跟在角标后面），否则会另起一行
/// 占掉一行高度。所以这里反过来 —— 正文由 [builder] 产出，容器把胶囊当参数
/// 传进去，译文/错误仍渲染在正文下方。
class DsTranslatedBody extends StatefulWidget {
  const DsTranslatedBody({
    super.key,
    required this.translator,
    required this.text,
    required this.colors,
    required this.builder,
    this.sessionId,
  });

  final CotTranslator translator;

  /// 发给内核的纯文本（正文原文，未格式化）。
  final String text;

  final DsColors colors;

  /// 正文渲染；[aiTail] 是要挂到 AI 角标右边的胶囊（不能翻时为 null）。
  final Widget Function(Widget? aiTail) builder;

  final String? sessionId;

  @override
  State<DsTranslatedBody> createState() => _DsTranslatedBodyState();
}

class _DsTranslatedBodyState extends State<DsTranslatedBody> {
  String? _translated;
  bool _busy = false;
  String? _error;

  bool get _expanded => _translated != null;

  Future<void> _toggle() async {
    if (_busy) return;
    if (_expanded) {
      setState(() => _translated = null);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await widget.translator.translate(
      widget.text,
      sessionId: widget.sessionId,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result.ok) {
        _translated = result.text;
      } else {
        _error = result.reason;
      }
    });
  }

  @override
  void didUpdateWidget(DsTranslatedBody old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      _translated = null;
      _error = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final offered = shouldOfferTranslation(widget.text);
    final chip = offered
        ? DsTranslateChip(
            label: L10n.tr('chatrender.s170'),
            busy: _busy,
            expanded: _expanded,
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
            colors: c,
            onTap: _toggle,
          )
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        widget.builder(chip),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: DsSpacing.thinkBodyPadTop),
            // 点一下重试：内核那边多数失败是暂时的，重试比让用户重进会话便宜。
            child: InkWell(
              onTap: _busy ? null : _toggle,
              borderRadius: BorderRadius.circular(DsSpacing.inlineCodeRadius),
              child: Text(
                _error!,
                style: DsTypography.codeBlockLabel.copyWith(
                  color: c.labelTertiary,
                ),
              ),
            ),
          ),
        if (_translated != null)
          Padding(
            padding: const EdgeInsets.only(top: DsSpacing.thinkBodyPadTop),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpacing.codeBlockPadH,
                vertical: DsSpacing.codeBlockPadV,
              ),
              decoration: BoxDecoration(
                color: c.bgOverlay,
                borderRadius: BorderRadius.circular(DsSpacing.inlineCodeRadius),
              ),
              child: SelectableText(
                _translated!,
                style: DsTypography.base.copyWith(color: c.labelPrimary),
              ),
            ),
          ),
      ],
    );
  }
}
