/// 语言选择控件（设置页分段 / 连接页下拉）。
///
/// 用户 2026-12-12 口径：语言三档（跟随系统 / 简体中文 / English），
/// 登录（连接）页与设置页共用同一个 [LocaleController]，改哪边都即时生效。
library;

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';
import '../design/l10n.dart';

String languageLabel(AppLanguage mode) {
  switch (mode) {
    case AppLanguage.system:
      return L10n.tr('lang.system');
    case AppLanguage.zh:
      return L10n.tr('lang.zh');
    case AppLanguage.en:
      return L10n.tr('lang.en');
  }
}

/// 设置页用：三档分段选择（与「界面风格」同款行式布局）。
class DsLanguageSegmented extends StatelessWidget {
  const DsLanguageSegmented({super.key, required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final controller = LocaleController.instance;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.settingsCardPadH,
          vertical: DsSpacing.settingsCardPadV,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              L10n.tr('lang.title'),
              style: DsTypography.base.copyWith(color: c.labelPrimary),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (final mode in AppLanguage.values) ...[
                  Expanded(
                    child: GestureDetector(
                      onTap: () => controller.setMode(mode),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: controller.mode == mode
                              ? c.chipSelectedBg
                              : c.drawerSearchFill,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          languageLabel(mode),
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: DsTypography.small.copyWith(
                            color: controller.mode == mode
                                ? c.chipSelectedFg
                                : c.labelSecondary,
                            fontWeight: controller.mode == mode
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (mode != AppLanguage.values.last) const SizedBox(width: 8),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Text(
              L10n.tr('lang.hint'),
              style: DsTypography.caption.copyWith(color: c.labelTertiary),
            ),
          ],
        ),
      ),
    );
  }
}

/// 连接页用：一行下拉（空间小，不放三格分段）。
class DsLanguageDropdown extends StatelessWidget {
  const DsLanguageDropdown({super.key, required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final controller = LocaleController.instance;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Align(
        alignment: Alignment.centerRight,
        child: PopupMenuButton<AppLanguage>(
          tooltip: L10n.tr('lang.title'),
          initialValue: controller.mode,
          onSelected: controller.setMode,
          itemBuilder: (context) => [
            for (final mode in AppLanguage.values)
              PopupMenuItem<AppLanguage>(
                value: mode,
                child: Row(
                  children: [
                    Icon(
                      controller.mode == mode
                          ? Icons.check
                          : Icons.translate_outlined,
                      size: 18,
                      color: controller.mode == mode
                          ? c.brand
                          : c.labelTertiary,
                    ),
                    const SizedBox(width: 8),
                    Text(languageLabel(mode)),
                  ],
                ),
              ),
          ],
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: c.drawerSearchFill,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.translate_outlined, size: 16, color: c.labelTertiary),
                const SizedBox(width: 6),
                Text(
                  languageLabel(controller.mode),
                  style: DsTypography.small.copyWith(
                    color: c.labelSecondary,
                  ),
                ),
                Icon(Icons.arrow_drop_down, size: 18, color: c.labelTertiary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
