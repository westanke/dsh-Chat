/// 有上限的长文本：**不内嵌滚动条**，超长时给「展开全文 / 收起全文」。
///
/// 2026-12-13 用户口径：「这个模式上滑下拉有时候就不动，只有展开的动」——
/// 展开的思考/工具卡里套 `SingleChildScrollView`，手指落在卡片上就被内层滚动吃掉，
/// 整个会话列表不动（嵌套滚动不会自动链到外层）。所以这里改成按行数截断 +
/// 显式展开按钮：拖拽永远归外层列表，卡片自己不吃手势。
library;

import 'package:material_ui/material_ui.dart';

import '../design/l10n.dart';
import '../design/tokens.dart';

class DsClampedText extends StatefulWidget {
  const DsClampedText({
    super.key,
    required this.text,
    required this.style,
    required this.maxHeight,
    required this.actionColor,
  });

  final String text;
  final TextStyle style;

  /// 收起的最大高度（按行高换算成行数，不做像素级裁剪）。
  final double maxHeight;

  /// 「展开全文 / 收起全文」的着色（调用方传主题色）。
  final Color actionColor;

  @override
  State<DsClampedText> createState() => _DsClampedTextState();
}

class _DsClampedTextState extends State<DsClampedText> {
  bool _open = false;

  int _maxLines() {
    final h = widget.style.height ?? 1.2;
    final size = widget.style.fontSize ?? 14;
    final n = (widget.maxHeight / (size * h)).floor();
    return n < 3 ? 3 : n;
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    if (text.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, box) {
        final maxLines = _maxLines();
        final painter = TextPainter(
          text: TextSpan(text: text, style: widget.style),
          maxLines: maxLines,
          textDirection: Directionality.of(context),
        )..layout(maxWidth: box.maxWidth);
        final clipped = painter.didExceedMaxLines;
        final body = Text(
          text,
          style: widget.style,
          maxLines: _open ? null : maxLines,
          overflow: _open ? TextOverflow.clip : TextOverflow.fade,
        );
        if (!clipped) return body;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            body,
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 2),
                child: Text(
                  L10n.tr(_open ? 'chatrender.s195' : 'chatrender.s194'),
                  style: DsTypography.caption.copyWith(
                    color: widget.actionColor,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
