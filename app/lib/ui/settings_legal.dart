part of 'settings_page.dart';

// ---------- 帮助与合规 ----------
//
// 上架要求：应用内必须能到达隐私政策与举报入口（鸿蒙 50104 §7.5、§12.17）。
// 举报走公开仓库 Issue（legal_docs.dart 的 kIssuesUrl），应用不运营服务器，
// 因此页内同时说明「无法直接删除第三方服务端内容」。
//
// 2026-11-30：新增「撤回同意并清除本地数据」入口（隐私政策第六节承诺）。

class _LegalSection extends StatelessWidget {
  const _LegalSection({required this.colors});

  final DsColors colors;

  void _open(BuildContext context, LegalDocKind kind) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LegalPage(kind: kind, colors: colors),
      ),
    );
  }

  /// 撤回同意并清除本地数据（隐私政策第六节承诺的入口）。
  ///
  /// 删的是本机上的 shared_preferences 与诊断日志；应用不运营服务器，
  /// 所以不存在「云端数据删除」这一步。撤回后同意标记被删除，重启应用会
  /// 重新出现同意页。
  Future<void> _wipeLocalData(BuildContext context) async {
    final c = colors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.bgLayer1,
        title: Text(
          L10n.tr('settings.s194'),
          style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
        ),
        content: Text(
          L10n.tr('settings.s195') +
              L10n.tr('settings.s196') +
              L10n.tr('settings.s197'),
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
            style: FilledButton.styleFrom(backgroundColor: c.brand),
            child: Text(
              L10n.tr('settings.s198'),
              style: DsTypography.smallStrong.copyWith(color: c.onBrand),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final done = await LocalDataWipe.wipeAll();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          done ? L10n.tr('settings.s199') : L10n.tr('settings.s200'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return _Section(
      colors: c,
      title: L10n.tr('settings.s201'),
      children: [
        _LinkRow(
          colors: c,
          icon: Icons.privacy_tip_outlined,
          title: L10n.tr('settings.s165'),
          subtitle: L10n.tr('settings.s202'),
          onTap: () => _open(context, LegalDocKind.privacy),
        ),
        _LinkRow(
          colors: c,
          icon: Icons.description_outlined,
          title: L10n.tr('settings.s166'),
          subtitle: L10n.tr('settings.s203'),
          onTap: () => _open(context, LegalDocKind.agreement),
        ),
        _LinkRow(
          colors: c,
          icon: Icons.flag_outlined,
          title: L10n.tr('settings.s167'),
          subtitle: L10n.tr('settings.s204', {'days': kReportSlaDays}),
          onTap: () => _open(context, LegalDocKind.report),
        ),
        _ActionRow(
          colors: c,
          icon: Icons.delete_outline,
          title: L10n.tr('settings.s205'),
          subtitle: L10n.tr('settings.s206'),
          onTap: () => _wipeLocalData(context),
        ),
      ],
    );
  }
}
