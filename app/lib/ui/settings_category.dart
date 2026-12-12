/// 设置页的分类折叠块（2026-12-12 用户口径：设置项太多 → 分类、按重要性排序、
/// 每类可收起、同一时刻只展开一个、标题下备注本类有什么）。
///
/// 只在 `settings_page.dart` 用：分类头是唯一可点的区域，展开体沿用各分区
/// 自己的 `_Section` 卡片，因此不需要给每个分区再加一层边框。
library;

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';

class DsSettingsCategory extends StatelessWidget {
  const DsSettingsCategory({
    super.key,
    required this.colors,
    required this.icon,
    required this.title,
    required this.summary,
    required this.expanded,
    required this.onToggle,
    required this.children,
  });

  final DsColors colors;
  final IconData icon;
  final String title;

  /// 一句话说明本类有什么（收起时也可见，省得逐层点开找）。
  final String summary;
  final bool expanded;
  final VoidCallback onToggle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpacing.settingsSectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: c.settingsSurface,
            borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onToggle,
              child: Semantics(
                button: true,
                expanded: expanded,
                label: title,
                excludeSemantics: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: DsSpacing.settingsCardPadH,
                    vertical: DsSpacing.settingsCardPadV,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: DsSpacing.settingsIconSize,
                        color: c.brand,
                      ),
                      const SizedBox(width: DsSpacing.settingsIconGap),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: DsTypography.base.copyWith(
                                color: c.labelPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              summary,
                              style: DsTypography.caption.copyWith(
                                color: c.labelTertiary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: DsSpacing.settingsIconGap),
                      AnimatedRotation(
                        turns: expanded ? 0.5 : 0,
                        duration: const Duration(milliseconds: 160),
                        child: Icon(
                          Icons.expand_more,
                          size: 20,
                          color: c.labelTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: expanded
                ? Padding(
                    padding: const EdgeInsets.only(
                      top: DsSpacing.settingsCategoryBodyGap,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
