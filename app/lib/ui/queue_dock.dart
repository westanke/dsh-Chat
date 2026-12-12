/// 排队管理（bridge `mobile-queue-v1` / IKX2AE）：输入条上方一行「排队 N 条」，
/// 点开面板逐条撤回 / 改插话 / 改写。队列身份用 inboxId（同文本可排两条）。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/queue.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'chat_queue_actions.dart';
import 'chat_state.dart';

/// 输入条上方的队列条：没有排队项时不占位（由调用方判空）。
class QueueDockBar extends StatelessWidget {
  const QueueDockBar({
    super.key,
    required this.entries,
    required this.colors,
    required this.onManage,
  });

  final List<QueueEntry> entries;
  final DsColors colors;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final first = entries.first;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        DsSpacing.composerMargin,
        DsSpacing.dockStackGap,
        DsSpacing.composerMargin,
        0,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
          onTap: onManage,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
            decoration: BoxDecoration(
              color: colors.bgLayer1,
              borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
              border: Border.all(color: colors.borderL2, width: 1),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.schedule_send_outlined,
                  size: DsSpacing.chipIconSize,
                  color: colors.labelTertiary,
                ),
                const SizedBox(width: 8),
                Text(
                  L10n.tr('ui-misc.s183'),
                  style: DsTypography.smallStrong.copyWith(
                    color: colors.labelSecondary,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    entries.length == 1
                        ? first.text.replaceAll('\n', ' ')
                        : L10n.tr('ui-misc.s184', {'count': entries.length}),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.caption.copyWith(
                      color: colors.labelPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  L10n.tr('ui-misc.s185'),
                  style: DsTypography.caption.copyWith(color: colors.brand),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.more_horiz,
                  size: DsSpacing.chipIconSize,
                  color: colors.labelTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 打开队列面板：逐条撤回 / 改插话 / 改写（改写带图项不给入口）。
Future<void> runQueueActions(
  BuildContext context,
  ChatState state,
  DsColors colors,
) async {
  if (state.queue.isEmpty) return;
  final action = await showModalBottomSheet<({QueueEntry entry, String kind})>(
    context: context,
    backgroundColor: colors.bgLayer1,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(DsSpacing.settingsCardPadH),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    L10n.tr('ui-misc.s186'),
                    style: DsTypography.baseStrong.copyWith(
                      color: colors.labelPrimary,
                    ),
                  ),
                ),
                Text(
                  L10n.tr('ui-misc.s187', {'count': state.queue.length}),
                  style: DsTypography.small.copyWith(
                    color: colors.labelTertiary,
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final entry in state.queue)
                  ListTile(
                    title: Text(
                      entry.text.isEmpty ? L10n.tr('ui-misc.s188') : entry.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: DsTypography.base.copyWith(
                        color: colors.labelPrimary,
                      ),
                    ),
                    subtitle: Text(
                      queueSlotLabel(entry),
                      style: DsTypography.small.copyWith(
                        color: colors.labelTertiary,
                      ),
                    ),
                    trailing: PopupMenuButton<String>(
                      color: colors.bgLayer1,
                      icon: Icon(
                        Icons.more_horiz,
                        size: DsSpacing.chipIconSize,
                        color: colors.labelTertiary,
                      ),
                      onSelected: (kind) => Navigator.pop(sheetContext, (
                        entry: entry,
                        kind: kind,
                      )),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'remove',
                          child: Text(
                            L10n.tr('ui-misc.s189'),
                            style: DsTypography.base.copyWith(
                              color: colors.labelPrimary,
                            ),
                          ),
                        ),
                        if (!entry.isNextStep)
                          PopupMenuItem(
                            value: 'steer',
                            child: Text(
                              L10n.tr('ui-misc.s190'),
                              style: DsTypography.base.copyWith(
                                color: colors.labelPrimary,
                              ),
                            ),
                          ),
                        if (entry.canEdit)
                          PopupMenuItem(
                            value: 'edit',
                            child: Text(
                              L10n.tr('ui-misc.s191'),
                              style: DsTypography.base.copyWith(
                                color: colors.labelPrimary,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: DsSpacing.settingsCardPadV),
        ],
      ),
    ),
  );
  if (action == null) return;
  final entry = action.entry;
  switch (action.kind) {
    case 'remove':
      await removeQueued(state, entry.inboxId);
    case 'steer':
      await steerQueued(state, entry.inboxId);
    case 'edit':
      if (!context.mounted) return;
      final edited = await _editQueuedText(context, entry, colors);
      if (edited == null) return;
      await editQueued(state, entry.inboxId, edited);
  }
  final error = state.lastError;
  if (error != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
  }
}

Future<String?> _editQueuedText(
  BuildContext context,
  QueueEntry entry,
  DsColors colors,
) => showDialog<String>(
  context: context,
  builder: (_) => _QueuedTextDialog(entry: entry, colors: colors),
);

/// 改写排队消息的对话框：**控制器由对话框自己持有**。
///
/// 2026-12-12 修：原来在 `showDialog` 返回后立刻 `controller.dispose()`。
/// 那个 future 在 `Navigator.pop` 的**同一次调用里**就完成了，而此时弹窗还在
/// 退场动画中：键盘收起会改 `MediaQuery.viewInsets`，弹窗里的 `TextField`
/// 再 rebuild 一次 → `InputDecorator` 的 `AnimatedBuilder` 去
/// `addListener` → 撞上
/// `A TextEditingController was used after being disposed`。
/// 真机（鸿蒙）现场直接升级成整屏红块（`Overlay` 里 `_dependents.isEmpty`
/// 断言），随后 App 被重启。
/// 同一坑在 `file_ops_sheet.dart` 的 `_RenameDialog` 上 2026-12-03 已经踩过一次。
class _QueuedTextDialog extends StatefulWidget {
  const _QueuedTextDialog({required this.entry, required this.colors});

  final QueueEntry entry;
  final DsColors colors;

  @override
  State<_QueuedTextDialog> createState() => _QueuedTextDialogState();
}

class _QueuedTextDialogState extends State<_QueuedTextDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.entry.text,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    return AlertDialog(
      backgroundColor: colors.bgLayer1,
      title: Text(
        L10n.tr('ui-misc.s192'),
        style: DsTypography.baseStrong.copyWith(color: colors.labelPrimary),
      ),
      content: TextField(
        controller: _controller,
        minLines: 2,
        maxLines: 6,
        autofocus: true,
        style: DsTypography.base.copyWith(color: colors.labelPrimary),
        decoration: InputDecoration(
          hintText: L10n.tr('ui-misc.s193'),
          hintStyle: DsTypography.small.copyWith(color: colors.labelTertiary),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(L10n.tr('ui-misc.s83')),
        ),
        TextButton(
          onPressed: () {
            final text = _controller.text.trim();
            if (text.isEmpty) return;
            Navigator.pop(context, text);
          },
          child: Text(L10n.tr('ui-misc.s102')),
        ),
      ],
    );
  }
}
