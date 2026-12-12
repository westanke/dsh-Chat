/// 本轮改动卡：「改动了 N 个文件」+ 逐文件增删行数 + 「查看改动」。
///
/// 对照 dsh-go（app/lib/ui/chat/widgets/change_card.dart）：最多列 3 行，
/// 底栏给「还有 N 个文件」；点任意一行或「查看改动」进逐文件 diff 页。
///
/// 数据来源：**先桥、失败回退本地**（`ui/workspace_change_source.dart`）。
/// 调用方给了 [source] 且桥支持 `workspace-changes-v1` 时用桥摘要（真实行号），
/// 否则沿用 `turn_changes.dart` 的本地推导；卡片右上角标明是哪一种。
library;

import 'package:material_ui/material_ui.dart';

import '../design/l10n.dart';
import '../design/tokens.dart';
import 'chat_diff_page.dart';
import 'turn_changes.dart';
import 'workspace_change_source.dart';

class ChangeCard extends StatefulWidget {
  const ChangeCard({
    super.key,
    required this.changes,
    required this.colors,
    this.source,
  });

  /// 本地推导结果（桥不可用 / 失败时的回退数据，也用于首屏占位）。
  final TurnChanges changes;
  final DsColors colors;

  /// 桥数据源；null 表示纯本地推导（老路径 / 测试）。
  final WorkspaceChangeSource? source;

  static const int _shownCount = 3;

  @override
  State<ChangeCard> createState() => _ChangeCardState();
}

class _ChangeCardState extends State<ChangeCard> {
  late WorkspaceChangeData _data = WorkspaceChangeData.local(widget.changes);

  /// 防串轮：快速翻历史时旧请求的应答不能盖掉新一卡。
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant ChangeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.changes, widget.changes) ||
        oldWidget.source != widget.source) {
      _data = WorkspaceChangeData.local(widget.changes);
      _resolve();
    }
  }

  Future<void> _resolve() async {
    final requestId = ++_requestId;
    final source = widget.source;
    if (source == null) return;
    final data = await resolveWorkspaceChanges(
      source: source,
      seq: widget.changes.anchorSeq,
      local: widget.changes,
    );
    if (!mounted || requestId != _requestId || data == null) return;
    setState(() => _data = data);
  }

  void _open(BuildContext context, int index) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ChatDiffPage(
          files: _data.changes.files,
          initialIndex: index,
          colors: widget.colors,
          source: _data.fromBridge ? widget.source : null,
          summary: _data.summary,
          seq: _data.changes.anchorSeq,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    final changes = _data.changes;
    final files = changes.files;
    final visible = files.take(ChangeCard._shownCount).toList();
    final hidden = files.length - visible.length;
    return Container(
      decoration: BoxDecoration(
        color: colors.bgLayer1,
        borderRadius: BorderRadius.circular(DsSpacing.bubbleRadius),
        border: Border.all(color: colors.borderL2),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                Icon(Icons.edit_note, size: 18, color: colors.labelSecondary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    L10n.tr('chatui.s65', {'count': files.length}),
                    style: DsTypography.smallStrong.copyWith(
                      color: colors.labelPrimary,
                    ),
                  ),
                ),
                // 来源标记只弱化提示，不抢标题：真实行号 / 本地推导二选一。
                Text(
                  _data.sourceLabel,
                  style: DsTypography.small.copyWith(
                    color: colors.labelTertiary,
                  ),
                ),
                if (files.length > 1) const SizedBox(width: 8),
                if (files.length > 1)
                  Text(
                    '+${changes.added}',
                    style: DsTypography.smallStrong.copyWith(
                      color: colors.diffAdd,
                    ),
                  ),
                if (files.length > 1) const SizedBox(width: 8),
                if (files.length > 1)
                  Text(
                    '−${changes.removed}',
                    style: DsTypography.smallStrong.copyWith(
                      color: colors.diffRemove,
                    ),
                  ),
              ],
            ),
          ),
          for (var i = 0; i < visible.length; i++)
            _FileRow(
              file: visible[i],
              colors: colors,
              onTap: () => _open(context, i),
            ),
          const SizedBox(height: 4),
          Container(height: 1, color: colors.borderL1),
          InkWell(
            onTap: () => _open(context, 0),
            child: ConstrainedBox(
              // dsh-go ChatCardFooter：minHeight 44。
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
                child: Row(
                  children: [
                    Text(
                      L10n.tr('chatui.s66'),
                      style: DsTypography.smallStrong.copyWith(
                        color: colors.brand,
                      ),
                    ),
                    const Spacer(),
                    if (hidden > 0)
                      Text(
                        L10n.tr('chatui.s67', {'count': hidden}),
                        style: DsTypography.small.copyWith(
                          color: colors.labelTertiary,
                        ),
                      ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: colors.labelTertiary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.file,
    required this.colors,
    required this.onTap,
  });

  final FileChange file;
  final DsColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // binary / oversized 的 +0 −0 不代表没改，用一句占位代替数字。
    final placeholder = workspacePlaceholderOf(file);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
        child: Row(
          children: [
            Icon(
              Icons.description_outlined,
              size: 16,
              color: colors.labelTertiary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.small.copyWith(
                      color: colors.labelPrimary,
                    ),
                  ),
                  if (file.directory.isNotEmpty)
                    Text(
                      file.directory,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DsTypography.codeBlockLabel.copyWith(
                        color: colors.labelTertiary,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (placeholder != null)
              Text(
                L10n.tr('chatui.s68'),
                style: DsTypography.small.copyWith(color: colors.labelTertiary),
              )
            else ...[
              Text(
                '+${file.added}',
                style: DsTypography.small.copyWith(color: colors.diffAdd),
              ),
              const SizedBox(width: 6),
              Text(
                '−${file.removed}',
                style: DsTypography.small.copyWith(color: colors.diffRemove),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
