/// 全屏 Markdown 文档查看页（文件卡第四轮反馈 6 改进）：
/// 点 .md 文件卡 → resolve + 取字节 → 本页渲染。可滚动看长文档。
/// 加载中转圈 / 失败给重试；顶部显示文件名。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../bridge/gateway.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'file_actions.dart';
import 'md_view.dart';
import 'window_class.dart';

/// 源码视图固定行高：与 [DsTypography.codeBlock]（fontSize 13, height 22/13）一致，
/// 用 itemExtent 钉死行高后 `jumpTo((startLine-1) * 行高)` 才能精确落到目标行，
/// 不需要 GlobalKey（聊天页跨 sliver 搬迁那条红线在这里也不沾）。
const double _codeLineHeight = 22.0;

/// 源码视图滚到起始行的 offset（纯函数，便于单测钉住边界）。
/// 行号 1 基；夹到 `[0, maxExtent]`，文件比一屏短时 maxExtent=0 → 停在顶部。
double sourceScrollOffsetForLine(
  int startLine,
  int lineCount,
  double lineHeight,
  double maxExtent,
) {
  if (lineCount <= 0) return 0;
  final idx = (startLine - 1).clamp(0, lineCount - 1);
  return (idx.toDouble() * lineHeight).clamp(
    0.0,
    maxExtent < 0 ? 0.0 : maxExtent,
  );
}

class MdViewerPage extends StatefulWidget {
  const MdViewerPage({
    super.key,
    required this.gateway,
    required this.absolutePath,
    required this.title,
    required this.colors,
    this.startLine,
    this.endLine,
  });

  final GatewayClient gateway;

  /// deliverables 事件里的服务器绝对路径（resolve 由本页内部完成）。
  final String absolutePath;
  final String title;
  final DsColors colors;

  /// 链接锚点里的起始行（1 基）。非 null 时改用带行号的源码视图并定位到该行。
  final int? startLine;

  /// 结束行（1 基，可选）。与 [startLine] 之间整段高亮。
  final int? endLine;

  @override
  State<MdViewerPage> createState() => _MdViewerPageState();
}

class _MdViewerPageState extends State<MdViewerPage> {
  String? _text;
  List<String> _lines = const [];
  Uint8List? _bytes;
  String? _error;
  bool _loading = true;
  int _size = 0;
  final ScrollController _codeScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _codeScroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resolved = await gatewayResolvePath(
        widget.gateway,
        widget.absolutePath,
      );
      final bytes = await gatewayReadFileBytes(
        widget.gateway,
        resolved.rootId,
        resolved.path,
      );
      if (!mounted) return;
      setState(() {
        _bytes = Uint8List.fromList(bytes);
        _text = utf8.decode(bytes, allowMalformed: true);
        _lines = LineSplitter.split(_text!).toList(growable: false);
        _size = bytes.length;
        _loading = false;
      });
      // 定位到起始行：等首帧把 ListView 建好，ScrollController 才有 clients。
      if (widget.startLine != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToStartLine());
      }
    } on RequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _error = L10n.tr('chatrender.s71', {'e': e});
        _loading = false;
      });
    }
  }

  /// 把起始行滚到可视区顶部。itemExtent 固定，offset 直接算，夹到可滚范围。
  void _jumpToStartLine() {
    final start = widget.startLine;
    if (start == null || !_codeScroll.hasClients || _lines.isEmpty) return;
    final target = sourceScrollOffsetForLine(
      start,
      _lines.length,
      _codeLineHeight,
      _codeScroll.position.maxScrollExtent,
    );
    _codeScroll.jumpTo(target);
  }

  String get _sizeLabel {
    final b = _size;
    if (b >= 1024 * 1024) return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
    if (b >= 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    return '$b B';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return Scaffold(
      backgroundColor: c.bgBase,
      appBar: AppBar(
        backgroundColor: c.bgBase,
        elevation: 0,
        actions: [
          if (_bytes != null && _error == null && !_loading)
            DshFileActions(
              name: widget.title,
              mime: 'text/markdown',
              bytes: _bytes,
              iconColor: c.labelPrimary,
            ),
        ],
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.title,
              overflow: TextOverflow.ellipsis,
              style: DsTypography.pageTitle.copyWith(color: c.labelPrimary),
            ),
            if (_size > 0 || widget.startLine != null)
              Text(
                [
                  if (widget.startLine != null) '第 ${widget.startLine} 行',
                  if (_size > 0) _sizeLabel,
                ].join(' · '),
                style: DsTypography.caption.copyWith(color: c.labelTertiary),
              ),
          ],
        ),
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
            : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(DsSpacing.screenPad),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: DsTypography.small.copyWith(color: c.danger),
                      ),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: _load,
                        child: Text(L10n.tr('chatrender.s2')),
                      ),
                    ],
                  ),
                ),
              )
            : widget.startLine != null
            ? _sourceView(c)
            : Center(
                child: ConstrainedBox(
                  // 二级页可读列（§4.16）：手机上就是屏宽，与会话页正文同一竖轴。
                  constraints: BoxConstraints(
                    maxWidth: readableColumnWidth(
                      MediaQuery.sizeOf(context).width,
                    ),
                  ),
                  // 长按可选、可复制（2026-12-03 真机反馈「打开 MD 文件不能复制」）：
                  // 正文与代码块都包进 SelectionArea，整篇按段落拖选，复制菜单由
                  // 系统给（与对话正文 chat_list.dart:430 同口径）。
                  child: SelectionArea(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.symmetric(
                        horizontal: DsSpacing.hMargin,
                        vertical: DsSpacing.screenPad,
                      ),
                      // 文档里的相对图片按**这个文件所在的目录**拼（不是会话 cwd）：
                      // `docs/guide.md` 里写 `![](img/a.png)` 指的是 `docs/img/a.png`。
                      child: DsMarkdownView(
                        text: _text ?? '',
                        colors: c,
                        cwd: _dirOf(widget.absolutePath),
                        loadImageBytes: (path) =>
                            _loadImageBytes(widget.gateway, path),
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  /// 带行号的源码视图（链接带 `#L` 锚点时用）：逐行渲染，起始行落在视口顶部。
  ///
  /// 与 `chat_diff_page.dart` 的行号 gutter 同一套 token（等宽 codeBlock / 定宽右对齐
  /// 行号列）；超长行用横向滚动看全，不换行——换行会破坏固定行高，定位就飘了。
  Widget _sourceView(DsColors c) {
    final start = widget.startLine;
    final end = widget.endLine ?? start;
    return ListView.builder(
      controller: _codeScroll,
      itemCount: _lines.length,
      itemExtent: _codeLineHeight,
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.screenPad),
      itemBuilder: (context, i) {
        final lineNo = i + 1;
        final highlighted = start != null && lineNo >= start && lineNo <= end!;
        return Container(
          color: highlighted ? c.brand.withValues(alpha: c.dark ? 0.18 : 0.10) : null,
          padding: const EdgeInsets.symmetric(horizontal: DsSpacing.screenPad),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 34,
                child: Text(
                  '$lineNo',
                  textAlign: TextAlign.right,
                  style: DsTypography.codeBlockLabel.copyWith(
                    color: c.labelTertiary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SelectableText(
                    _lines[i].isEmpty ? ' ' : _lines[i],
                    style: DsTypography.codeBlock.copyWith(
                      color: c.mdCodeBlockText,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 路径的父目录（以 / 结尾去掉，保证 `$dir/$rel` 不会拼出双斜杠）。
String _dirOf(String absolutePath) {
  final at = absolutePath.lastIndexOf('/');
  return at <= 0 ? absolutePath : absolutePath.substring(0, at);
}

/// 取文档里的图片字节：`root-resolve` 帧 → `roots/{id}/content`（与会话正文同一条路）。
Future<Uint8List> _loadImageBytes(
  GatewayClient gateway,
  String absolutePath,
) async {
  final resolved = await gatewayResolvePath(gateway, absolutePath);
  final bytes = await gatewayReadFileBytes(
    gateway,
    resolved.rootId,
    resolved.path,
  );
  return Uint8List.fromList(bytes);
}
