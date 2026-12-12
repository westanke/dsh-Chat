/// 逐文件 diff 页：多文件横向切换 + 逐次修改的红绿差异块。
///
/// 对照 dsh-go（app/lib/ui/chat/diff_page.dart）。默认数据来自本轮工具调用的
/// arguments / meta.diffs（ui/turn_changes.dart），没有真实行号时显示
/// 「行号未知」——不猜；给了桥数据源（[ChatDiffPage.source] + [summary]）时，
/// 进页面取当前文件那一段、滑到下一页再取下一页，拿到真实行号后按行号渲染。
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../design/l10n.dart';
import '../bridge/workspace_changes.dart';
import '../design/tokens.dart';
import 'code_diff.dart';
import 'turn_changes.dart';
import 'workspace_change_source.dart';

class ChatDiffPage extends StatefulWidget {
  const ChatDiffPage({
    super.key,
    required this.files,
    required this.colors,
    this.initialIndex = 0,
    this.source,
    this.summary,
    this.seq,
  });

  /// 本地推导（或桥摘要映射）出来的文件清单，也是懒加载前的占位数据。
  final List<FileChange> files;
  final DsColors colors;
  final int initialIndex;

  /// 桥数据源；null 表示纯本地推导，不发起任何请求。
  final WorkspaceChangeSource? source;

  /// 桥摘要（[source] 非空时才有）：按文件 index 回查增删行数。
  final WorkspaceChangeSummary? summary;

  /// 桥侧一轮改动的 seq；不写就用 [summary] 的 turn。
  final int? seq;

  @override
  State<ChatDiffPage> createState() => _ChatDiffPageState();
}

class _ChatDiffPageState extends State<ChatDiffPage> {
  late int _index = widget.files.isEmpty
      ? 0
      : widget.initialIndex.clamp(0, widget.files.length - 1);
  late final PageController _pageCtrl = PageController(initialPage: _index);

  /// index → 已从桥取回的单文件 diff。
  final Map<int, FileChange> _resolved = <int, FileChange>{};

  /// index → 正在请求（转圈）；index → 失败原因（给重试）。
  final Set<int> _loading = <int>{};
  final Map<int, String> _failed = <int, String>{};

  FileChange _fileAt(int i) => _resolved[i] ?? widget.files[i];
  int get _added => _sum((f) => f.added);
  int get _removed => _sum((f) => f.removed);

  /// 对每个文件取当前值后求和（Header 的 +N −N 要跟着懒加载更新）。
  int _sum(int Function(FileChange) pick) => List.generate(
    widget.files.length,
    _fileAt,
  ).fold(0, (sum, f) => sum + pick(f));

  @override
  void initState() {
    super.initState();
    if (widget.files.isNotEmpty) _ensureLoaded(_index);
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  /// 懒加载：已取过 / 正在取 / 取失败（等用户点重试）都不重复发。
  Future<void> _ensureLoaded(int i) async {
    final seq = widget.seq ?? widget.summary?.turn;
    final source = widget.source;
    if (seq == null || source == null) return;
    if (i < 0 || i >= widget.files.length) return;
    if (_resolved.containsKey(i) || _loading.contains(i)) return;
    setState(() => _loading.add(i));
    try {
      final file = await source.loadDiff(
        seq: seq,
        index: i,
        summaryFile: widget.summary?.fileAt(i),
      );
      if (!mounted) return;
      setState(() => _resolved[i] = file);
      // 预取下一页，滑动时不至于每次都停在转圈上（不阻塞当前页）。
      if (i + 1 < widget.files.length) _ensureLoaded(i + 1);
    } catch (error) {
      if (!mounted) return;
      setState(() => _failed[i] = workspaceChangeErrorMessage(error));
    } finally {
      if (mounted) setState(() => _loading.remove(i));
    }
  }

  void _retry(int i) {
    setState(() => _failed.remove(i));
    _ensureLoaded(i);
  }

  /// 左右滑动切文件：PageView 自带吸附动画，滑到哪页就同步到 tab。
  void _goto(int i) {
    if (i < 0 || i >= widget.files.length || i == _index) return;
    _pageCtrl.animateToPage(
      i,
      duration: DsMotion.scrollSettle,
      curve: Curves.easeOutCubic,
    );
  }

  void _copyPath() {
    Clipboard.setData(ClipboardData(text: _fileAt(_index).path));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(L10n.tr('chatui.s78')),
        duration: Duration(milliseconds: 1200),
      ),
    );
  }

  /// 顶栏：返回 / 本轮改动统计 / 复制路径。
  Widget _header(DsColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 10, 4),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: Icon(Icons.arrow_back, color: colors.labelPrimary),
            tooltip: L10n.tr('chatui.s79'),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  L10n.tr('chatui.s80'),
                  style: DsTypography.h4.copyWith(color: colors.labelPrimary),
                ),
                Text(
                  L10n.tr('chatui.s81', {
                    'count': widget.files.length,
                    'added': _added,
                    'removed': _removed,
                  }),
                  style: DsTypography.small.copyWith(
                    color: colors.labelTertiary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: _copyPath,
            icon: Icon(Icons.link, color: colors.labelSecondary),
            tooltip: L10n.tr('chatui.s82'),
          ),
        ],
      ),
    );
  }

  /// 单页正文：路径标题（居中、跟页走）+ 统计 + 差异 / 转圈 / 失败重试。
  Widget _body(int i, DsColors colors) {
    final file = _fileAt(i);
    final hasLineNo = hasWorkspaceLineNumbers(file);
    final placeholder = workspacePlaceholderOf(file);
    final meta = placeholder != null
        ? L10n.tr('chatui.s68')
        : hasLineNo
        ? L10n.tr('chatui.s83')
        : L10n.tr('chatui.s84', {'count': file.edits});
    final waiting = _loading.contains(i);
    final error = _failed[i];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        // 这一块就是「当前文件的标题」：左右滑页时它会换，居中才像标题
        // （2026-12-03 真机反馈「内容变了标题也变，但标题不居中」）。
        Text(
          file.path,
          textAlign: TextAlign.center,
          style: DsTypography.codeBlockLabel.copyWith(
            color: colors.labelSecondary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '+${file.added}  −${file.removed}  $meta',
          textAlign: TextAlign.center,
          style: DsTypography.small.copyWith(color: colors.labelTertiary),
        ),
        const SizedBox(height: 12),
        if (waiting && file.hunks.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (error != null && file.hunks.isEmpty)
          _loadFailed(error, colors, () => _retry(i))
        else
          _Hunks(file: file, colors: colors, showLineNo: hasLineNo),
      ],
    );
  }

  Widget _loadFailed(String message, DsColors colors, VoidCallback retry) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          Text(
            message,
            textAlign: TextAlign.center,
            style: DsTypography.small.copyWith(color: colors.labelTertiary),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: retry,
            child: Text(
              L10n.tr('chatui.s85'),
              style: DsTypography.smallStrong.copyWith(color: colors.brand),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    return Scaffold(
      backgroundColor: colors.bgBase,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(colors),
            _FileTabs(
              files: widget.files,
              index: _index,
              colors: colors,
              onSelect: _goto,
            ),
            // 左右滑动切上一个/下一个文件（问题 5）：横向手势交给 PageView，
            // 页内纵向滚动仍由各页 ListView 处理，两者不抢。
            Expanded(
              child: PageView.builder(
                controller: _pageCtrl,
                itemCount: widget.files.length,
                onPageChanged: (i) {
                  setState(() => _index = i);
                  _ensureLoaded(i);
                },
                itemBuilder: (context, i) => _body(i, colors),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FileTabs extends StatefulWidget {
  const _FileTabs({
    required this.files,
    required this.index,
    required this.colors,
    required this.onSelect,
  });

  final List<FileChange> files;
  final int index;
  final DsColors colors;
  final ValueChanged<int> onSelect;

  @override
  State<_FileTabs> createState() => _FileTabsState();
}

class _FileTabsState extends State<_FileTabs> {
  final ScrollController _ctrl = ScrollController();

  @override
  void didUpdateWidget(covariant _FileTabs old) {
    super.didUpdateWidget(old);
    // 左右滑页时把选中的那枚 chip 带进可视区，否则标题条停在旧位置，
    // 看起来像是「标题没跟着变」。
    if (old.index != widget.index) _revealSelected();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _revealSelected() {
    if (!_ctrl.hasClients) return;
    // chip 宽度不定（文件名长短不同），按平均宽估一个位置再夹到可滚范围内。
    const double chipStep = 132;
    final target = (widget.index * chipStep - 60).clamp(
      0.0,
      _ctrl.position.maxScrollExtent,
    );
    _ctrl.animateTo(
      target,
      duration: DsMotion.scrollSettle,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final files = widget.files;
    final index = widget.index;
    final colors = widget.colors;
    return SizedBox(
      height: 44,
      child: ListView.separated(
        controller: _ctrl,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: files.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final selected = i == index;
          final file = files[i];
          return Center(
            child: InkWell(
              onTap: () => widget.onSelect(i),
              borderRadius: BorderRadius.circular(18),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: selected ? colors.brand.withValues(alpha: 0.12) : null,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: selected ? colors.brand : colors.borderL2,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      file.name,
                      style: DsTypography.small.copyWith(
                        color: selected ? colors.brand : colors.labelSecondary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '+${file.added}',
                      style: DsTypography.codeBlockLabel.copyWith(
                        color: colors.diffAdd,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '−${file.removed}',
                      style: DsTypography.codeBlockLabel.copyWith(
                        color: colors.diffRemove,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 全部差异块：本地推导用「第 N 次修改」，桥投影用「第 N 段差异」。
class _Hunks extends StatelessWidget {
  const _Hunks({
    required this.file,
    required this.colors,
    required this.showLineNo,
  });

  final FileChange file;
  final DsColors colors;
  final bool showLineNo;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final hunk in file.hunks) ...[
          Text(
            showLineNo
                ? L10n.tr('chatui.s86', {'index': hunk.index})
                : L10n.tr('chatui.s87', {'index': hunk.index}),
            style: DsTypography.smallStrong.copyWith(
              color: colors.labelSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Container(
            decoration: BoxDecoration(
              color: colors.mdCodeBlockBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colors.borderL1),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final line in hunk.lines) _row(line)],
            ),
          ),
          const SizedBox(height: 16),
        ],
      ],
    );
  }

  Widget _row(CodeDiffLine line) {
    // 占位说明（二进制 / 过大 / 未知 kind）：不画 +/-，也不冒充代码行。
    if (line.note) {
      return Container(
        color: colors.mdCodeBlockBg,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text(
          line.text,
          softWrap: true,
          style: DsTypography.small.copyWith(color: colors.labelTertiary),
        ),
      );
    }
    final (prefix, fg, bg) = switch (line.type) {
      CodeDiffLineType.add => ('+ ', colors.diffAdd, colors.diffAddBg),
      CodeDiffLineType.del => ('- ', colors.diffRemove, colors.diffRemoveBg),
      CodeDiffLineType.ctx => (
        '  ',
        colors.mdCodeBlockText,
        colors.mdCodeBlockBg,
      ),
    };
    final text = Text(
      '$prefix${line.text}',
      softWrap: true,
      style: DsTypography.codeBlock.copyWith(
        color: fg,
        fontFamily: 'monospace',
      ),
    );
    return Container(
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: line.lineNo == null
          ? text
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 真实行号 gutter：定宽右对齐，行号位数变化时正文不左右跳。
                SizedBox(
                  width: 34,
                  child: Text(
                    '${line.lineNo}',
                    textAlign: TextAlign.right,
                    style: DsTypography.codeBlockLabel.copyWith(
                      color: colors.labelTertiary,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(child: text),
              ],
            ),
    );
  }
}
