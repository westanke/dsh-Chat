/// 「本次更新」变更清单的展示件（启动更新弹窗与设置页「检查更新」共用）。
///
/// 变更来源见 `bridge/release_notes.dart`：Gitee / GitHub 的 compare 接口，
/// 取两个 tag 之间的提交标题。拿不到就显示不出来，不算错误。
library;

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';
import '../design/l10n.dart';

/// 变更清单区块：标题 + 逐条要点（最多 [maxItems] 条）。
class ReleaseChangesSection extends StatelessWidget {
  const ReleaseChangesSection({
    super.key,
    required this.colors,
    required this.changes,
    this.maxItems = 8,
  });

  final DsColors colors;
  final List<String> changes;
  final int maxItems;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    if (changes.isEmpty) return const SizedBox.shrink();
    final items = changes.take(maxItems).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          L10n.tr('settings.s59'),
          style: DsTypography.smallStrong.copyWith(color: c.labelSecondary),
        ),
        const SizedBox(height: 6),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6, right: 6),
                  child: Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.labelTertiary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    item,
                    style: DsTypography.caption.copyWith(
                      color: c.labelTertiary,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
