/// Markdown 渲染视图 —— 与官方 App 对齐的核心。
/// 布局/间距/配色全部依据 docs/design-tokens.md（官方 Web token + 真机 6 屏像素实测）。
/// 渲染引擎 gpt_markdown 1.4.0；语法高亮用其内置 val_highlight（随 Brightness 切换）。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/tokens.dart';
import 'ai_origin_mark.dart';
import 'md_code_block.dart';
import 'md_image.dart';
import 'md_table.dart';

/// 把 `- [x] foo` / `* [ ] foo` 规整成 `[x] foo`。
///
/// gpt_markdown 1.4.0 的任务列表标记只认行首的 `[x] `（plusparse/scanner.dart:318
/// checkboxMarker），带 `- ` 前缀的行会先被 listMarker 吃掉变成普通无序列表项，
/// 于是屏幕上出现「圆点 + 勾选框」叠加 —— 官方只有勾选框、没有圆点。
String normalizeTaskLists(String text) {
  if (!text.contains('[x]') && !text.contains('[X]') && !text.contains('[ ]')) {
    return text;
  }
  final buffer = StringBuffer();
  for (final line in text.split('\n')) {
    final match = _taskListLine.firstMatch(line);
    if (match != null) {
      buffer
        ..write(match.group(1))
        ..write(' ')
        ..write(match.group(2));
    } else {
      buffer.write(line);
    }
    buffer.write('\n');
  }
  // 去掉循环末尾多加的一个换行（split 已保留原有行数）。
  final out = buffer.toString();
  return out.substring(0, out.length - 1);
}

/// 行首缩进 + 列表符号 + 勾选框 → 只留勾选框。
final RegExp _taskListLine = RegExp(r'^\s*[-*+]\s+(\[[ xX]\])\s+(.*)$');

/// 紧贴上一行的表格块前补一个空行。
///
/// gpt_markdown 1.4.0 的块解析只在「空行之后」才开始认 GFM 表格
/// （block_parser.dart:415-470；离屏探针实测 `说明：\n| A | B |\n| --- |` 得到 tables=0），
/// 于是整段被吞成普通段落 —— 屏幕上就是一堆竖线文字贴在说明行下面。
/// 官方 Web 渲染器认这种写法（GFM 规范也允许表格紧跟段落），所以这里先规整再交给引擎：
/// **只补换行，不动任何单元格内容**；围栏代码块内部整段跳过（代码里的 `|` 不是表格）。
String normalizeTables(String text) {
  if (!text.contains('|')) return text;
  final lines = text.split('\n');
  final out = <String>[];
  var inFence = false;
  for (final line in lines) {
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
      inFence = !inFence;
      out.add(line);
      continue;
    }
    if (!inFence && _isTableRow(line) && out.isNotEmpty) {
      final prev = out.last;
      if (prev.trim().isNotEmpty && !_isTableRow(prev)) {
        out.add('');
      }
    }
    out.add(line);
  }
  return out.join('\n');
}

/// 行首（可带缩进）就是 `|` —— 表格行的最小充分特征。
bool _isTableRow(String line) => line.trimLeft().startsWith('|');

/// 对话里的一条 Markdown 内容（助手回复 / 思考流共用）。
class DsMarkdownView extends StatelessWidget {
  const DsMarkdownView({
    super.key,
    required this.text,
    required this.colors,
    this.streaming = false,
    this.small = false,
    this.onLinkTap,
    this.onOpenPath,
    this.aiMark = false,
    this.aiMarkTail,
    this.cwd,
    this.cwdOf,
    this.loadImageBytes,
  });

  final String text;
  final DsColors colors;
  final bool streaming;

  /// 思考流样式（官方 .ds-think-content：14/24，块间距收紧）。
  final bool small;

  /// 链接点击的测试注入点；为空时走外接浏览器（线上口径）。
  final void Function(String url)? onLinkTap;

  /// 工作区文件路径出口：返回 true 表示已处理（不再交给系统浏览器）。
  final Future<bool> Function(String raw)? onOpenPath;

  /// 会话工作目录：正文里的相对图片路径按它拼绝对路径。
  final String? cwd;

  /// cwd 的实时取法（见 `DsMarkdownImage.cwdOf`）。
  final String? Function()? cwdOf;

  /// 工作区图片取字节（绝对路径 → 字节）。为空时本地图片只显示文件卡。
  final WorkspaceImageBytes? loadImageBytes;

  /// 行内 AI 显式标识：正文末尾的最后一个字后面挂一个「AI」角标
  /// （鸿蒙 50104 §12.17；见 ui/ai_origin_mark.dart）。仅助手回复正文开启。
  final bool aiMark;

  /// 挂在 AI 角标**右边同一行**的附属控件（当前是「译」胶囊）。
  ///
  /// 2026-12-12 用户口径：「把翻译的两个图标移动到 红色的 AI 后面」——
  /// 正文尾巴上的小按钮跟角标同行，不另起一行。
  final Widget? aiMarkTail;

  @override
  Widget build(BuildContext context) {
    final base = small
        ? DsTypography.small.copyWith(color: colors.labelPrimary)
        : DsTypography.base.copyWith(color: colors.labelPrimary);
    final brightness = colors.dark ? Brightness.dark : Brightness.light;

    final theme = GptMarkdownThemeData(
      brightness: brightness,
      linkColor: colors.link,
      autoAddDividerLineAfterH1: false,
      h1: DsTypography.h1.copyWith(color: colors.labelPrimary),
      h2: DsTypography.h2.copyWith(color: colors.labelPrimary),
      h3: DsTypography.h3.copyWith(color: colors.labelPrimary),
      h4: DsTypography.h4.copyWith(color: colors.labelPrimary),
      h5: DsTypography.h4.copyWith(color: colors.labelPrimary),
      h6: DsTypography.h4.copyWith(color: colors.labelPrimary),
      hrLineThickness: 1,
      hrLineColor: colors.borderL2,
      hrLinePadding: EdgeInsets.zero,
      inlineCode: InlineCodeStyle(
        fontFamily: DsTypography.codeFamily,
        fontSizeFactor: 0.875,
        color: colors.labelPrimary,
        backgroundColor: colors.mdInlineCodeBg,
        borderRadius: const Radius.circular(DsSpacing.inlineCodeRadius),
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.inlineCodePadH,
        ),
      ),
      styleSheet: GptMarkdownStyleSheet(
        blockSpacing: DsSpacing.blockGap.toDouble(),
        heading: HeadingStyle(
          // top 16 + 块间距 16 = 官方标题上边距 32；下方块间距 16 即官方 16。
          padding: const EdgeInsets.only(top: DsSpacing.blockGap),
          showDivider: false,
        ),
        blockQuote: BlockQuoteStyle(
          barWidth: DsSpacing.quoteBarWidth.toDouble(),
          barColor: colors.quoteBar,
          padding: const EdgeInsets.only(
            left: DsSpacing.quotePadLeft - DsSpacing.quoteBarWidth,
          ),
          margin: const EdgeInsets.only(top: DsSpacing.blockGap),
        ),
        codeBlock: CodeBlockStyle(
          backgroundColor: colors.mdCodeBlockBg,
          borderColor: colors.none,
          borderRadius: const Radius.circular(DsSpacing.codeBlockRadius),
          padding: const EdgeInsets.all(DsSpacing.codeBlockPad),
          headerPadding: const EdgeInsets.fromLTRB(
            DsSpacing.codeBlockPad,
            DsSpacing.codeBlockPad,
            DsSpacing.codeBlockPad,
            0,
          ),
          fontSize: DsTypography.codeBlock.fontSize,
          textColor: colors.labelPrimary,
          showLanguageLabel: true,
          showCopyButton: true,
        ),
        table: TableStyle(
          borderColor: colors.tableBorder,
          borderWidth: 1,
          cellPadding: const EdgeInsets.symmetric(
            vertical: DsSpacing.cellPadV,
            horizontal: DsSpacing.cellPadH,
          ),
          headerTextStyle: DsTypography.tableHead.copyWith(
            color: colors.labelPrimary,
          ),
        ),
        hr: HrStyle(thickness: 1, color: colors.borderL2),
        list: ListStyle(
          markerTextStyle: DsTypography.base.copyWith(color: colors.listMarker),
        ),
        sourceTag: SourceTagStyle(
          backgroundColor: colors.mdCitationBg,
          textStyle: DsTypography.citation.copyWith(color: colors.labelPrimary),
        ),
        link: LinkStyle(color: colors.link, decoration: TextDecoration.none),
      ),
    );

    return GptMarkdownTheme(
      gptThemeData: theme,
      child: GptMarkdown(
        aiMark
            ? injectAiMarkDirective(normalizeTables(normalizeTaskLists(text)))
            : normalizeTables(normalizeTaskLists(text)),
        style: base,
        isStreaming: streaming,
        useDollarSignsForLatex: true,
        // 行内 AI 角标的哨兵段在此换回角标控件（inline_directive.dart 两段式）。
        inlineDirectives: aiMark
            ? [aiMarkDirective(colors, tail: aiMarkTail)]
            : const <InlineDirective>[],
        // 链接可点（真机反馈第四轮 5）：外接浏览器打开，失败静默
        // （desktop/无法处理 scheme 时 launchUrl 抛异常，不打断聊天）。
        onLinkTap: (url, _) => _openLink(url),
        // 图片自绘（真机反馈 2026-12-03）：`![](app/build/shots/x.png)` 这类
        // 工作区路径默认渲染成灰底裂图（手机读不到宿主机的文件）。这里换成
        // 三路分派 —— 网络图 / data: / 走网关取字节的工作区图，失败给文件卡。
        imageBuilder: (ctx, url, w, h) => DsMarkdownImage(
          url: url,
          colors: colors,
          width: w,
          height: h,
          cwd: cwd,
          cwdOf: cwdOf,
          loadBytes: loadImageBytes,
        ),
        // 代码块自绘：官方是灰底 + 「python … 复制」纯文字 banner + 分隔线，
        // 内置 CodeField 的语言标签是 surfaceContainerHighest 粉色 pill，
        // 高亮主题也写死成 val_highlight 默认色，与官方 Atom One Light 不符。
        codeBuilder: (context, name, code, closed) =>
            DsCodeBlock(name: name, code: code, colors: colors),
        // 表格自绘：官方有「表格 + 复制/下载/展开」banner，表头白底，
        // 内置表格表头取 surfaceContainerHighest（淡紫粉）且无 banner。
        // config 必须传下去：单元格里的链接要继承 onLinkTap（问题 1）。
        tableBuilder: (context, rows, textStyle, config) =>
            DsTable(rows: rows, colors: colors, config: config),
        // 上游 bug 绕行：gpt_markdown 1.4.0 把 Material Checkbox 塞进 WidgetSpan，
        // 中文行高下会算出 ~10 万像素宽度 → RenderFlex 溢出（debug 屏上那块红底黄黑斜纹）。
        // 自己画方框 + Expanded 文本，顺便贴近官方的「☑ 已完成」观感。
        checkboxBuilder: (context, checked, content, style) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 6),
              child: Icon(
                checked ? Icons.check_box : Icons.check_box_outline_blank,
                size: 18,
                color: checked ? colors.brand : colors.listMarker,
              ),
            ),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }

  /// 链接出口：测试注入优先，否则外接浏览器（失败静默）。
  void _openLink(String url) {
    final custom = onLinkTap;
    if (custom != null) {
      custom(url);
      return;
    }
    final pathSink = onOpenPath;
    if (pathSink != null) {
      // 工作区文件（绝对/相对路径）先在应用内打开；不是文件再走浏览器。
      unawaited(
        pathSink(url).then((handled) {
          if (handled) return;
          final uri = Uri.tryParse(url);
          if (uri != null) unawaited(_launchExternal(uri));
        }),
      );
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    unawaited(_launchExternal(uri));
  }

  static Future<void> _launchExternal(Uri uri) async {
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Exception {
      // 无浏览器/不支持的 scheme：忽略（链接本来就是可选跳转）。
    }
  }
}
