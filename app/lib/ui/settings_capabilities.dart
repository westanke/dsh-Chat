part of 'settings_page.dart';

// ---------- 能力位（全量展示，用户可关非必要项） ----------

/// 能力位分区：按 14 个功能类型分组，全量列出 [kCapabilityMetas] 60 位。
///
/// 手机窄屏可读性（用户 2026-12-22 追加口径）：
/// - **分组默认收起**，点分组才展开——60 行一次铺满会淹掉整个设置页；
/// - 每行只三段短文字：功能名 / 一句「干啥的」/ 位名 + 短状态标签；
/// - 说明最多两行、位名一行，长位名省略号收尾，不撑破窄屏。
class _CapabilitiesSection extends StatefulWidget {
  const _CapabilitiesSection({required this.colors, required this.gateway});

  final DsColors colors;
  final GatewayClient? gateway;

  @override
  State<_CapabilitiesSection> createState() => _CapabilitiesSectionState();
}

class _CapabilitiesSectionState extends State<_CapabilitiesSection> {
  /// 默认全收起：手机上先看到 14 个分组名，按需展开。
  final Set<String> _openGroups = <String>{};

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final gw = widget.gateway;
    final total = kCapabilityMetas.length;
    final available = gw == null
        ? 0
        : kCapabilityMetas.where((m) => gw.hasCapability(m.bit)).length;
    return _Section(
      colors: c,
      title: '${L10n.tr('capability.sectionTitle')} · $available/$total',
      children: [
        for (final group in kCapabilityGroups) ...[
          _groupHeader(c, group),
          if (_openGroups.contains(group))
            for (final meta in kCapabilityMetas)
              if (meta.group == group) _row(c, gw, meta),
        ],
      ],
    );
  }

  Widget _groupHeader(DsColors c, String group) {
    final count = kCapabilityMetas.where((m) => m.group == group).length;
    final open = _openGroups.contains(group);
    return InkWell(
      onTap: () => setState(() {
        if (open) {
          _openGroups.remove(group);
        } else {
          _openGroups.add(group);
        }
      }),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.settingsCardPadH,
          vertical: DsSpacing.settingsCardPadV,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '${L10n.tr('capability.group.$group')} · $count',
                style: DsTypography.smallStrong.copyWith(color: c.brand),
              ),
            ),
            Icon(
              open ? Icons.expand_less : Icons.expand_more,
              size: 18,
              color: c.labelTertiary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(DsColors c, GatewayClient? gw, CapabilityMeta meta) {
    final provided = gw?.hasCapability(meta.bit) ?? false;
    final essential = meta.essential;
    final on = essential || (provided && appSettings.capabilityEnabled(meta.bit));
    final tag = essential
        ? L10n.tr('capability.tag.essential')
        : !provided
        ? L10n.tr('capability.tag.missing')
        : !appSettings.capabilityEnabled(meta.bit)
        ? L10n.tr('capability.tag.disabled')
        : L10n.tr('capability.tag.provided');
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsCardPadH,
        vertical: DsSpacing.settingsCardPadV / 2,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  L10n.tr(meta.labelKey),
                  style: DsTypography.smallStrong.copyWith(color: c.labelPrimary),
                ),
                const SizedBox(height: 1),
                Text(
                  L10n.tr(meta.descKey),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.caption.copyWith(color: c.labelSecondary),
                ),
                const SizedBox(height: 1),
                Text(
                  '${meta.bit} · $tag',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.caption.copyWith(color: c.labelTertiary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            value: on,
            onChanged: essential || !provided
                ? null
                : (v) => appSettings.setCapabilityEnabled(meta.bit, v),
            activeThumbColor: c.brand,
          ),
        ],
      ),
    );
  }
}
