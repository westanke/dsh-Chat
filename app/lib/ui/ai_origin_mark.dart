/// AI 生成内容的显式标识（角标「AI」）。
///
/// 依据：鸿蒙 50104 §12.17 要求对文本等生成合成内容添加显式标识；《人工智能
/// 生成合成内容标识办法》要求提示可被用户明显感知。标识是**行内**的：挂在助手
/// 回复正文的最后一个字后面（2026-12-01 用户反馈，原为正文右上角），配 Tooltip
/// 与 Semantics（读屏能读到完整说明），保证不是只有一个装饰性小字。
///
/// 实现走 gpt_markdown 的 `InlineDirective`：角标不是 Markdown 文本，不能被
/// 解析器拆走，所以先把一个不可见哨兵段插到正文末尾，再由引擎在渲染时换回
/// 角标控件（`inline_directive.dart` 的 mask/expand 两段式）。哨兵落在代码围栏
/// 内会被引擎当代码原样保留，因此插入前先做围栏感知（见 [injectAiMarkDirective]）。
///
/// 标识样式写在用户协议里（lib/ui/legal_docs.dart 第四节），改样式要同步改文本。
library;

import 'package:material_ui/material_ui.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import '../design/tokens.dart';
import '../design/l10n.dart';

/// 用户协议里承诺的标识文案；Tooltip 与读屏共用一份，避免两处漂移。
String get kAiOriginTooltip => L10n.tr('shell.s16');

/// 等待/空闲态的提示文案（会话页「活动」条在思考无输出、命令无结果、
/// 等待中的空档展示）。用词比角标 Tooltip 更直接：提醒用户此刻屏幕上的
/// 内容来自 AI，请注意甄别使用。
String get kAiGeneratedNotice => L10n.tr('shell.s17');

/// 导出/复制文本的显式标识（《人工智能生成合成内容标识办法》第四条）。
///
/// 应用内角标只存在于渲染层，复制/导出后不随文本带走；第四条要求「服务提供者
/// 提供下载、复制、导出等功能时，应当确保文件中含有满足要求的显式标识」，
/// 故在导出/复制的文本末尾追加一条明确的 AI 生成提示，保证脱离界面仍带标识。
String get kAiExportMark => L10n.tr('shell.s18');

/// 给导出/复制的文本追加显式标识；空文本或已含标识则原样返回（避免重复）。
String withAiExportMark(String text) {
  final t = text.trim();
  if (t.isEmpty || t.contains(kAiExportMark)) return text;
  return '$text\n\n$kAiExportMark';
}

/// 哨兵段的开头/结尾（Private Use Area，模型不会自然产出）。
///
/// 避开引擎自用的 `\u{E010}`–`\u{E013}`（指令与 pattern 的掩码哨兵，
/// 见 vendor/gpt_markdown/lib/inline_directive.dart）。
const String kAiMarkDirectiveOpen = '\u{E020}';
const String kAiMarkDirectiveClose = '\u{E021}';

/// 一个空的角标哨兵段：`open` 紧跟 `close`，载荷为空（角标不携带文本）。
const String kAiMarkDirectiveToken =
    '$kAiMarkDirectiveOpen$kAiMarkDirectiveClose';

/// AI 角标控件本身（浅红「AI」小角标）。
///
/// 行内使用时由 [aiMarkDirectiveSpan] 包成 `WidgetSpan` 放进正文流。
class AiOriginMark extends StatelessWidget {
  const AiOriginMark({super.key, required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Semantics(
      label: kAiOriginTooltip,
      button: false,
      child: Tooltip(
        message: kAiOriginTooltip,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.aiMarkPadH,
            vertical: DsSpacing.aiMarkPadV,
          ),
          decoration: BoxDecoration(
            color: c.aiMarkBg,
            borderRadius: BorderRadius.circular(DsSpacing.aiMarkRadius),
            border: Border.all(color: c.aiMarkBorder, width: 0.5),
          ),
          child: Text(
            'AI',
            style: DsTypography.citation.copyWith(
              color: c.aiMarkFg,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
            ),
          ),
        ),
      ),
    );
  }
}

/// 行内角标跨度：正文末尾的最后一个字后面直接跟一个「AI」角标。
///
/// `PlaceholderAlignment.middle` 让角标在行内与文字居中对齐，不把正文行撑高。
///
/// [tail] 挂在角标**右边同一行**（2026-12-12 用户口径：「把翻译的两个图标移动到
/// 红色的 AI 后面」）—— 正文尾巴上的附属控件跟着角标走，不再另起一行，
/// 少占一行高度；传 null 时就是原来那个孤零零的角标。
InlineSpan aiMarkDirectiveSpan(DsColors colors, {Widget? tail}) {
  final mark = AiOriginMark(colors: colors);
  if (tail == null) {
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: mark,
    );
  }
  return WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [mark, const SizedBox(width: DsSpacing.sepGap), tail],
    ),
  );
}

/// 构造行内角标的 `InlineDirective`，交给 `GptMarkdown(inlineDirectives: …)`。
InlineDirective aiMarkDirective(DsColors colors, {Widget? tail}) => InlineDirective(
  open: kAiMarkDirectiveOpen,
  close: kAiMarkDirectiveClose,
  builder: (context, payload, style) => aiMarkDirectiveSpan(colors, tail: tail),
);

/// 把角标哨兵段插到正文末尾的最后一个字后面，返回可直接渲染的正文。
///
/// 规则：
/// - 正文为空不插（空回复不出角标，与旧行为一致）。
/// - 正常段落直接挂在最后一个字后面（行内，用户要的「最后一个字的后面」）。
/// - 末尾落在**未闭合的代码围栏**里时不插：哨兵在围栏内会被引擎当代码原样
///   保留，不如等围栏闭合后的下一次渲染再挂。
/// - 末尾是表格行 / 分隔线 / 围栏收尾行时另起一行挂，避免角标钻进表格单元格
///   或代码块里。
String injectAiMarkDirective(String text) {
  if (text.trim().isEmpty) return text;

  final lines = text.split('\n');
  var inFence = false;
  String? fenceChar;
  int? fenceLen;
  var lastNonEmpty = -1;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.trim().isNotEmpty) lastNonEmpty = i;
    if (inFence) {
      if (_isRunLine(line.trim(), fenceChar) &&
          line.trim().length >= (fenceLen ?? 3)) {
        inFence = false;
        fenceChar = null;
        fenceLen = null;
      }
      continue;
    }
    final opener = _fenceOpener(line.trim());
    if (opener != null) {
      inFence = true;
      fenceChar = opener.char;
      fenceLen = opener.len;
    }
  }

  if (lastNonEmpty < 0) return text;
  // 末尾还在未闭合的围栏里：跳过，等围栏闭合后自会补上。
  if (inFence) return text;

  final last = lines[lastNonEmpty].trim();
  final standalone =
      last.startsWith('|') || _isBareFence(last) || _isThematicBreak(last);
  if (standalone) {
    lines.insert(lastNonEmpty + 1, kAiMarkDirectiveToken);
  } else {
    lines[lastNonEmpty] =
        lines[lastNonEmpty].trimRight() + kAiMarkDirectiveToken;
  }
  return lines.join('\n');
}

/// 行首（可带缩进）的围栏开头：```` ``` ```` / `~~~`，返回围栏字符与长度。
({String char, int len})? _fenceOpener(String trimmed) {
  if (trimmed.isEmpty) return null;
  final c = trimmed.codeUnitAt(0);
  if (c != 0x60 && c != 0x7E) return null;
  final char = String.fromCharCode(c);
  var len = 0;
  while (len < trimmed.length && trimmed.codeUnitAt(len) == c) {
    len++;
  }
  return len >= 3 ? (char: char, len: len) : null;
}

/// 整行都是同一个字符且长度够，即为「只由该字符组成的行」。
///
/// `expected` 为空时不限定字符（用于围栏收尾行的判定）。
bool _isRunLine(String trimmed, String? expected) {
  if (trimmed.length < 3) return false;
  final c = trimmed.codeUnitAt(0);
  final char = String.fromCharCode(c);
  if (expected != null && char != expected) return false;
  return trimmed.split('').every((s) => s == char);
}

/// 整行只有反引号或波浪号：围栏收尾行（此时围栏必已闭合）。
bool _isBareFence(String trimmed) =>
    _isRunLine(trimmed, '`') || _isRunLine(trimmed, '~');

/// `---` / `***` / `___` 之类的分隔线。
bool _isThematicBreak(String trimmed) =>
    _isRunLine(trimmed, '-') ||
    _isRunLine(trimmed, '*') ||
    _isRunLine(trimmed, '_');
