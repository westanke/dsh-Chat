/// 抽屉的状态筛选行（2026-11-22 对齐 dsh-go `drawer_filter_bar.dart`）：
/// 「全部对话 ⌄」+ 四个安静胶囊（全部 / 运行中 / 待确认 / 未读）。
///
/// 计数为 0 时不拼数字（dsh-go 同一口径：只有 >0 才写「待确认 2」）。
/// 这一行纯展示 + 回调上行，状态留在抽屉本体（`SessionsDrawerState`）。
library;

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';
import '../design/l10n.dart';

/// 抽屉列表的状态筛选档位。
enum DrawerFilter {
  all('sessions.s150'),
  running('sessions.s151'),
  pending('sessions.s152'),
  unread('sessions.s88');

  const DrawerFilter(this.labelKey);

  /// 胶囊文案的 l10n 键（enum 常量必须是编译期常量，不能直接存译文）。
  final String labelKey;
}

class DrawerFilterBar extends StatelessWidget {
  const DrawerFilterBar({
    super.key,
    required this.colors,
    required this.filter,
    required this.onFilter,
    required this.runningCount,
    required this.pendingCount,
    required this.unreadCount,
    required this.scopeLabel,
    required this.onScopeTap,
  });

  final DsColors colors;
  final DrawerFilter filter;
  final ValueChanged<DrawerFilter> onFilter;

  /// 三档计数（0 = 不拼数字）。
  final int runningCount;
  final int pendingCount;
  final int unreadCount;

  /// 「全部对话」那一行当前的文字（选了某个工作区时换成它的名字）。
  final String scopeLabel;

  /// 点「全部对话」→ 选范围（全部工作区 / 某一个）。
  final VoidCallback onScopeTap;

  int _countOf(DrawerFilter f) => switch (f) {
    DrawerFilter.all => 0,
    DrawerFilter.running => runningCount,
    DrawerFilter.pending => pendingCount,
    DrawerFilter.unread => unreadCount,
  };

  String _labelOf(DrawerFilter f) {
    final n = _countOf(f);
    final label = L10n.tr(f.labelKey);
    return n > 0 ? '$label $n' : label;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 范围行：文字 + 下拉箭头（点开选工作区）。
        SizedBox(
          height: DsSpacing.drawerScopeRowHeight,
          child: InkWell(
            onTap: onScopeTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpacing.drawerToolbarPadH,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.forum_outlined,
                    size: 18,
                    color: colors.labelSecondary,
                  ),
                  const SizedBox(width: DsSpacing.drawerSearchIconGap),
                  Flexible(
                    child: Text(
                      scopeLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DsTypography.small.copyWith(
                        color: colors.labelPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.keyboard_arrow_down,
                    size: 18,
                    color: colors.labelSecondary,
                  ),
                ],
              ),
            ),
          ),
        ),
        // 胶囊行：能一行放下就一行，放不下（英文 / 大字号）自动换行 ——
        // 原来横向滚动会把末档切一半，看起来像按钮坏了（2026-12-12）。
        Padding(
          padding: const EdgeInsets.fromLTRB(
            DsSpacing.drawerFilterPadH,
            DsSpacing.drawerFilterPadTop,
            DsSpacing.drawerFilterPadH,
            DsSpacing.drawerFilterPadBottom,
          ),
          child: Wrap(
            spacing: DsSpacing.drawerFilterGap,
            runSpacing: DsSpacing.drawerFilterGap,
            children: [for (final f in DrawerFilter.values) _capsule(f)],
          ),
        ),
      ],
    );
  }

  Widget _capsule(DrawerFilter f) {
    final on = f == filter;
    return Semantics(
      button: true,
      selected: on,
      label: _labelOf(f),
      excludeSemantics: true,
      child: Material(
        color: on ? colors.chipSelectedBg : colors.drawerSearchFill,
        borderRadius: BorderRadius.circular(
          DsSpacing.drawerFilterChipHeight / 2,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onFilter(f),
          child: SizedBox(
            height: DsSpacing.drawerFilterChipHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpacing.drawerFilterChipPadH,
              ),
              // widthFactor: 1 —— Wrap 里按文字宽度收紧，否则胶囊会被拉满整行。
              child: Center(
                widthFactor: 1,
                child: Text(
                  _labelOf(f),
                  style: DsTypography.caption.copyWith(
                    color: on ? colors.chipSelectedFg : colors.labelSecondary,
                    fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
