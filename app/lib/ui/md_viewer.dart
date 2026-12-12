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

class MdViewerPage extends StatefulWidget {
  const MdViewerPage({
    super.key,
    required this.gateway,
    required this.absolutePath,
    required this.title,
    required this.colors,
  });

  final GatewayClient gateway;

  /// deliverables 事件里的服务器绝对路径（resolve 由本页内部完成）。
  final String absolutePath;
  final String title;
  final DsColors colors;

  @override
  State<MdViewerPage> createState() => _MdViewerPageState();
}

class _MdViewerPageState extends State<MdViewerPage> {
  String? _text;
  Uint8List? _bytes;
  String? _error;
  bool _loading = true;
  int _size = 0;

  @override
  void initState() {
    super.initState();
    _load();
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
        _size = bytes.length;
        _loading = false;
      });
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
            if (_size > 0)
              Text(
                _sizeLabel,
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
}

/// 路径的父目录（以 / 结尾去掉，保证 `$dir/$rel` 不会拼出双斜杠）。
String _dirOf(String absolutePath) {
  final at = absolutePath.lastIndexOf('/');
  return at <= 0 ? absolutePath : absolutePath.substring(0, at);
}

/// 取文档里的图片字节：`roots/resolve` → `roots/{id}/content`（与会话正文同一条路）。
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
