part of 'settings_page.dart';

// ---------- 通用组件 ----------

class _Section extends StatelessWidget {
  const _Section({
    required this.colors,
    required this.title,
    required this.children,
  });

  final DsColors colors;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpacing.settingsSectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              title,
              style: DsTypography.smallStrong.copyWith(color: c.labelSecondary),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: c.settingsSurface,
              borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ],
      ),
    );
  }
}

/// 可点击行（右侧带 chevron）：隐私政策 / 用户协议 / 投诉与举报的入口。
class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.colors,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final DsColors colors;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.settingsCardPadH,
          vertical: DsSpacing.settingsCardPadV,
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: c.brand),
            const SizedBox(width: DsSpacing.settingsIconGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: DsTypography.base.copyWith(color: c.labelPrimary),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.small.copyWith(color: c.labelTertiary),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 20, color: c.labelTertiary),
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.colors,
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final DsColors colors;
  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsCardPadH,
        vertical: DsSpacing.settingsCardPadV,
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: c.brand),
          const SizedBox(width: DsSpacing.settingsIconGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.base.copyWith(color: c.labelPrimary),
                ),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.small.copyWith(color: c.labelTertiary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.colors,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final DsColors colors;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.settingsCardPadH,
          vertical: DsSpacing.settingsCardPadV,
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: c.brand),
            const SizedBox(width: DsSpacing.settingsIconGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: DsTypography.base.copyWith(color: c.labelPrimary),
                  ),
                  Text(
                    subtitle,
                    style: DsTypography.small.copyWith(color: c.labelTertiary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.colors,
    required this.title,
    required this.description,
    required this.value,
    required this.onChanged,
  });

  final DsColors colors;
  final String title;
  final String description;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsCardPadH,
        vertical: DsSpacing.settingsCardPadV,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: DsTypography.base.copyWith(color: c.labelPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: DsTypography.caption.copyWith(color: c.labelTertiary),
                ),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged, activeThumbColor: c.brand),
        ],
      ),
    );
  }
}

class _SegmentedRow<T extends Enum> extends StatelessWidget {
  const _SegmentedRow({
    required this.colors,
    required this.label,
    required this.values,
    required this.selected,
    required this.labels,
    required this.onChanged,
    this.description,
  });

  final DsColors colors;
  final String label;

  /// 可选说明文字（官方通用设置的行描述，如「选择希望看到多少工具调用细节」）。
  final String? description;
  final List<T> values;
  final T selected;
  final Map<T, String> labels;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    // 四档在窄屏一行放不下（鸿蒙 360dp 会把末档切掉，英文更长），拆两行等分；
    // 三档及以下一行等分铺满。等分后每档都能整词显示，不再需要横向滚动。
    final rows = values.length > 3
        ? [
            values.sublist(0, (values.length + 1) ~/ 2),
            values.sublist((values.length + 1) ~/ 2),
          ]
        : [values];
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsCardPadH,
        vertical: DsSpacing.settingsCardPadV,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: DsTypography.base.copyWith(color: c.labelPrimary)),
          if (description != null) ...[
            const SizedBox(height: 2),
            Text(
              description!,
              style: DsTypography.caption.copyWith(color: c.labelTertiary),
            ),
          ],
          const SizedBox(height: 8),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: DsSpacing.settingsChipGap),
            _pillRow(c, rows[i]),
          ],
        ],
      ),
    );
  }

  Widget _pillRow(DsColors c, List<T> row) {
    // IntrinsicHeight + stretch：同一行两个药丸等高（长标签换行后不出现高低不齐）。
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < row.length; i++) ...[
            if (i > 0) const SizedBox(width: DsSpacing.settingsChipGap),
            Expanded(child: _pill(c, row[i])),
          ],
        ],
      ),
    );
  }

  Widget _pill(DsColors c, T value) {
    final isSelected = value == selected;
    return Semantics(
      button: true,
      selected: isSelected,
      container: true,
      child: GestureDetector(
        onTap: () => onChanged(value),
        behavior: HitTestBehavior.opaque,
        child: Container(
          constraints: const BoxConstraints(
            minHeight: DsSpacing.settingsPillHeight,
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.settingsChipPadH,
            vertical: DsSpacing.settingsChipPadV,
          ),
          decoration: BoxDecoration(
            color: isSelected ? c.chipSelectedBg : c.settingsField,
            borderRadius: BorderRadius.circular(DsSpacing.settingsChipRadius),
          ),
          child: Text(
            labels[value] ?? value.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: DsTypography.small.copyWith(
              color: isSelected ? c.chipSelectedFg : c.labelPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _ScopeChip extends StatelessWidget {
  const _ScopeChip({required this.colors, required this.label});

  final DsColors colors;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsChipPadH,
        vertical: DsSpacing.settingsChipPadV,
      ),
      decoration: BoxDecoration(
        color: c.settingsField,
        borderRadius: BorderRadius.circular(DsSpacing.settingsChipRadius),
      ),
      child: Text(
        _labelFor(label),
        style: DsTypography.caption.copyWith(color: c.labelSecondary),
      ),
    );
  }

  static String _labelFor(String scope) =>
      {
        'chat.read': L10n.tr('settings.s52'),
        'chat.write': L10n.tr('settings.s53'),
        'files.read': L10n.tr('settings.s54'),
        'files.write': L10n.tr('settings.s55'),
        'files.delete': L10n.tr('settings.s56'),
        'settings.read': L10n.tr('settings.s57'),
        'settings.write': L10n.tr('settings.s58'),
      }[scope] ??
      scope;
}

class _WarningBanner extends StatelessWidget {
  const _WarningBanner({required this.colors, required this.text});

  final DsColors colors;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsCardPadH,
        vertical: DsSpacing.settingsCardPadV,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: c.settingsWarnBg,
          borderRadius: BorderRadius.circular(DsSpacing.inlineCodeRadius),
        ),
        child: Text(
          text,
          style: DsTypography.small.copyWith(color: c.settingsWarnFg),
        ),
      ),
    );
  }
}
