/// 设置页「诊断日志」分区（`part of settings_page.dart`）。
///
/// 2026-12-08 从 settings_sections.dart 拆出守宪法 §7：记录开关、读取（复制）、
/// 分享、清空（二次确认）、正文图片缓存开关与清理。
part of 'settings_page.dart';

class _DiagnosticsSection extends StatefulWidget {
  const _DiagnosticsSection({required this.colors});

  final DsColors colors;

  @override
  State<_DiagnosticsSection> createState() => _DiagnosticsSectionState();
}

class _DiagnosticsSectionState extends State<_DiagnosticsSection> {
  /// 缓存占用在「清理」后要重算，所以按 State 里的计数触发重建。
  int _cacheTick = 0;

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final cache = AssetCache.instance;
    final usage = cache == null ? L10n.tr('settings.s79') : cache.usageLabel();
    // ignore: unused_local_variable
    final _ = _cacheTick;
    return _Section(
      colors: c,
      title: L10n.tr('settings.s80'),
      children: [
        _SwitchRow(
          colors: c,
          title: L10n.tr('settings.s81'),
          description: L10n.tr('settings.s82'),
          value: appSettings.diagLog,
          onChanged: appSettings.setDiagLog,
        ),
        _ActionRow(
          colors: c,
          icon: Icons.description_outlined,
          title: L10n.tr('settings.s83'),
          subtitle: L10n.tr('settings.s84', {'size': DshLog.sizeLabel()}),
          onTap: () => _copyLog(context),
        ),
        _ActionRow(
          colors: c,
          icon: Icons.ios_share,
          title: L10n.tr('settings.s85'),
          subtitle: L10n.tr('settings.s86'),
          onTap: () => _shareLog(context),
        ),
        _ActionRow(
          colors: c,
          icon: Icons.cleaning_services_outlined,
          title: L10n.tr('settings.s87'),
          subtitle: L10n.tr('settings.s88'),
          onTap: () => _clearLog(context),
        ),
        _SwitchRow(
          colors: c,
          title: L10n.tr('settings.s89'),
          description: L10n.tr('settings.s90'),
          value: appSettings.imageCache,
          onChanged: appSettings.setImageCache,
        ),
        _ActionRow(
          colors: c,
          icon: Icons.photo_library_outlined,
          title: L10n.tr('settings.s91'),
          subtitle: usage,
          onTap: () => _clearImageCache(context),
        ),
      ],
    );
  }

  Future<void> _copyLog(BuildContext context) async {
    // 只取尾部：整份 2 MB 进剪贴板会被截断（参考实现实测 2 MB 截）。
    final text = DshLog.tailText();
    final messenger = ScaffoldMessenger.of(context);
    if (text.isEmpty) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(L10n.tr('settings.s92'), style: DsTypography.small),
        ),
      );
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    // 回读对账：Android 上读取剪贴板可能因后台限制失败，读不到不报错，
    // 只把「已写入」改成「已复制（未校验）」。
    var verified = true;
    try {
      final back = await Clipboard.getData(Clipboard.kTextPlain);
      verified = back?.text == text;
    } catch (_) {
      verified = false;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          verified ? L10n.tr('settings.s93') : L10n.tr('settings.s94'),
          style: DsTypography.small,
        ),
      ),
    );
  }

  Future<void> _shareLog(BuildContext context) async {
    final text = DshLog.tailText();
    final messenger = ScaffoldMessenger.of(context);
    if (text.isEmpty) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(L10n.tr('settings.s92'), style: DsTypography.small),
        ),
      );
      return;
    }
    final ok = await DshPlatform.share(text);
    if (!ok && mounted) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(L10n.tr('settings.s95'), style: DsTypography.small),
        ),
      );
    }
  }

  Future<void> _clearLog(BuildContext context) async {
    final c = widget.colors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.bgLayer1,
        title: Text(
          L10n.tr('settings.s96'),
          style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
        ),
        content: Text(
          L10n.tr('settings.s97'),
          style: DsTypography.small.copyWith(
            color: c.labelSecondary,
            height: 1.6,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              L10n.tr('settings.s76'),
              style: DsTypography.small.copyWith(color: c.labelTertiary),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(L10n.tr('settings.s98'), style: DsTypography.small),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final removed = DshLog.clear();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          removed < 0
              ? L10n.tr('settings.s99')
              : L10n.tr('settings.s100', {'size': formatBytes(removed)}),
          style: DsTypography.small,
        ),
      ),
    );
  }

  Future<void> _clearImageCache(BuildContext context) async {
    final c = widget.colors;
    final cache = AssetCache.instance;
    if (cache == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.tr('settings.s79'), style: DsTypography.small),
        ),
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.bgLayer1,
        title: Text(
          L10n.tr('settings.s101'),
          style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
        ),
        content: Text(
          L10n.tr('settings.s102', {'usage': cache.usageLabel()}),
          style: DsTypography.small.copyWith(
            color: c.labelSecondary,
            height: 1.6,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              L10n.tr('settings.s76'),
              style: DsTypography.small.copyWith(color: c.labelTertiary),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(L10n.tr('settings.s103'), style: DsTypography.small),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final removed = await cache.clear();
    clearImageMemoryCache();
    if (!context.mounted) return;
    setState(() => _cacheTick++);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          removed == 0
              ? L10n.tr('settings.s104')
              : L10n.tr('settings.s105', {'size': formatBytes(removed)}),
          style: DsTypography.small,
        ),
      ),
    );
  }
}

// ---------- 关于 ----------
