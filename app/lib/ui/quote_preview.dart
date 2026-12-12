// ---------- 引用追问：QuoteTarget 模型 / 引用横幅 / 发给模型的文本 ----------
//
// 定位：输入条上方的「引用横幅」与消息操作条的「引用」入口共用的数据与渲染。
// 引用状态本身（当前有没有选中的 QuoteTarget、清空、发送时拼接）由调用方
// （ChatState / composer 装配层）持有；本文件不碰任何全局状态。

library;

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';
import '../design/l10n.dart';

/// 引用来源：谁说的。
///
/// 官方界面的引用横幅用「你 / 助手」区分；存枚举而不是字符串，
/// 免得调用方各自写 '你' / 'user' 造成口径漂移。
enum QuoteAuthor {
  you('chatrender.s161'),
  assistant('chatrender.s162'),

  /// 正文里框选出来的片段（2026-12-08）：不归属某一条消息，只标「正文」。
  body('chatrender.s163');

  const QuoteAuthor(this._key);

  /// 展示与发送文案里的称呼。
  String get label => L10n.tr(_key);

  final String _key;
}

/// 一条被引用的消息（不可变）。
///
/// [text] 只用于横幅展示（最多 [previewMaxChars] 字，超出补「…」）；
/// [fullText] 保留原文全文，`composeQuotedMessage` 发送时用它，避免长文
/// 被 280 字预览截断后模型看不到后半段。
class QuoteTarget {
  QuoteTarget({
    required this.messageSeq,
    required this.author,
    required String text,
    this.messageId,
  }) : fullText = text,
       text = _clip(text);

  /// 正文里框选的一段文字（长按选中 → 菜单「引用」）。
  ///
  /// 选段可能横跨多条消息，也可能只是半句，所以不归到某个 seq 上：
  /// [messageSeq] 记 -1，横幅与发送文案都不写 `#seq`。
  factory QuoteTarget.selection(String text) {
    return QuoteTarget(messageSeq: -1, author: QuoteAuthor.body, text: text);
  }

  /// 从消息角色字符串构造（'user' → 你，其它 → 助手）。
  ///
  /// 便于调用方直接拿 `ChatMessage.role` 转换，不用在两处写映射。
  factory QuoteTarget.fromRole({
    required int messageSeq,
    required String role,
    required String text,
    String? messageId,
  }) {
    return QuoteTarget(
      messageSeq: messageSeq,
      author: role == 'user' ? QuoteAuthor.you : QuoteAuthor.assistant,
      text: text,
      messageId: messageId,
    );
  }

  /// 横幅预览最多保留多少字（按 Unicode 码点算，不会切坏 emoji）。
  static const previewMaxChars = 280;

  /// 服务端消息序号（流式消息为 -1）。
  final int messageSeq;

  /// 引用来源。
  final QuoteAuthor author;

  /// 横幅展示用文本：≤ [previewMaxChars] 字，超出部分以「…」收尾。
  final String text;

  /// 原文全文（不截断），发送给模型时使用。
  final String fullText;

  /// 服务端消息 id（协议里有就带上，便于后续按 id 定位；可空）。
  final String? messageId;

  /// 称呼（「你」/「助手」/「正文」），给不 import 枚举的调用方用。
  String get authorLabel => author.label;

  /// 发送文案里的引用头：选段没有 seq，只写来源。
  String get composeLabel => messageSeq < 0
      ? L10n.tr('chatrender.s164', {'author': author.label})
      : L10n.tr('chatrender.s165', {'seq': messageSeq, 'author': author.label});

  /// 正文里对应的行主键（`u<seq>` / `a<seq>`，见 chat_rows.dart）；选段没有
  /// 锚点，回 null（点横幅不做跳转）。
  String? get rowKey {
    if (messageSeq < 0) return null;
    return switch (author) {
      QuoteAuthor.you => 'u$messageSeq',
      QuoteAuthor.assistant => 'a$messageSeq',
      QuoteAuthor.body => null,
    };
  }

  static String _clip(String raw) {
    final runes = raw.runes;
    if (runes.length <= previewMaxChars) return raw;
    return '${String.fromCharCodes(runes.take(previewMaxChars))}…';
  }

  @override
  bool operator ==(Object other) =>
      other is QuoteTarget &&
      other.messageSeq == messageSeq &&
      other.author == author &&
      other.fullText == fullText &&
      other.messageId == messageId;

  @override
  int get hashCode => Object.hash(messageSeq, author, fullText, messageId);

  @override
  String toString() =>
      'QuoteTarget(#$messageSeq ${author.label}, ${fullText.length} 字)';
}

/// 8 行以内不折叠；超过 20 行时保留首尾各 8 行，中间用「…」占一行。
const _foldThreshold = 20;

/// 横幅正文：只有零宽字符/空白时给一句可读兜底，避免看起来是空条。
String _visiblePreview(String raw) {
  final stripped = raw.replaceAll(
    RegExp(r'[\s\u200B\u200C\u200D\u2060\uFE0E\uFE0F\uFEFF]'),
    '',
  );
  return stripped.isEmpty ? L10n.tr('chatrender.s167') : raw;
}

const _foldHead = 8;
const _foldTail = 8;

/// 把引用目标 + 用户输入拼成发给模型的文本。
///
/// 格式：`> 引用（#seq 助手）：原文\n\n用户输入`；原文多行时每行补 `> `，
/// 超过 20 行折叠成「首 8 行 + … + 尾 8 行」。用户输入为空（含全空白）时
/// 只回引用块——空发送由调用方拦，这里只负责格式。
String composeQuotedMessage(QuoteTarget quote, String input) {
  final shown = _foldLines(quote.fullText);
  final buf = StringBuffer()
    ..write('> ${quote.composeLabel}：')
    ..write(shown.first);
  for (final line in shown.skip(1)) {
    buf
      ..write('\n')
      ..write('> ')
      ..write(line);
  }
  if (input.trim().isEmpty) return buf.toString();
  return '$buf\n\n$input';
}

List<String> _foldLines(String raw) {
  final lines = raw.split('\n');
  if (lines.length <= _foldThreshold) return lines;
  return [
    ...lines.take(_foldHead),
    '…',
    ...lines.skip(lines.length - _foldTail),
  ];
}

/// 输入条上方的引用横幅。
///
/// 左侧竖线 + 「引用 #seq 你/助手」+ 两行截断原文 + 关闭按钮。
/// 横幅本身点击默认不做事（[onTap] 留给「滚动到原消息」这类后续需求）；
/// 关闭按钮只回 [onClear]，不会冒泡到 [onTap]。
class QuotePreview extends StatelessWidget {
  const QuotePreview({
    super.key,
    required this.quote,
    required this.onClear,
    this.colors = const DsColors(false),
    this.onTap,
  });

  final QuoteTarget quote;
  final VoidCallback onClear;

  /// 配色（跟随页面主题；不传按浅色）。
  final DsColors colors;

  /// 点横幅（不是关闭按钮）的回调；null 时横幅不接手势。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final banner = Container(
      // 左右与输入条同边距（composerMargin）——横幅要像输入条的一部分。
      margin: const EdgeInsets.symmetric(horizontal: DsSpacing.composerMargin),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.mdCitationBg,
        borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 左侧竖线：与 markdown blockquote 同一 token（2dp / quoteBar）。
            Container(width: DsSpacing.quoteBarWidth, color: c.quoteBar),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  DsSpacing.codeBlockPad,
                  DsSpacing.actionIconGap,
                  DsSpacing.actionIconGap,
                  DsSpacing.actionIconGap,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            // 2026-12-08 选段引用：seq=-1 时不能印出「#-1」，
                            // 选段用「引用（正文）」，普通引用保持原横幅文案。
                            quote.messageSeq < 0
                                ? quote.composeLabel
                                : '${L10n.tr('chatrender.s168', {
                                        'seq': quote.messageSeq,
                                      })}${quote.author.label}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: DsTypography.smallStrong.copyWith(
                              color: c.labelSecondary,
                            ),
                          ),
                          Text(
                            _visiblePreview(quote.text),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: DsTypography.small.copyWith(
                              color: c.labelTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _ClearButton(colors: c, onClear: onClear),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (onTap == null) return banner;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: banner,
    );
  }
}

class _ClearButton extends StatelessWidget {
  const _ClearButton({required this.colors, required this.onClear});

  final DsColors colors;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    // 28 点击格：36 会把两行横幅撑得过高，28 仍比关闭图标（16）大一圈。
    return Tooltip(
      message: L10n.tr('chatrender.s169'),
      child: InkResponse(
        onTap: onClear,
        radius: 16,
        child: SizedBox.square(
          dimension: 28,
          child: Center(
            child: Icon(Icons.close, size: 16, color: colors.labelTertiary),
          ),
        ),
      ),
    );
  }
}

/// 长按选中正文时，系统菜单里我们那一项要排在最**前**面。
///
/// [platformItems] 是当前平台的默认项（复制 / 全选 / iOS 的翻译与检索…）。
/// 只重排、不改写：原来「引用」追加在末尾，Android 上要横滑到最后才看得见，
/// 最常用的这一项反而最难按。
List<ContextMenuButtonItem> selectionQuoteMenuItems(
  List<ContextMenuButtonItem> platformItems,
  VoidCallback onQuote,
) {
  return <ContextMenuButtonItem>[
    ContextMenuButtonItem(
      label: L10n.tr('chatrender.s145'),
      onPressed: onQuote,
    ),
    ...platformItems,
  ];
}
