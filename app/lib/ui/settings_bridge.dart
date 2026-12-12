part of 'settings_page.dart';

// ---------- 桥版本 ----------
//
// 2026-11-30 新增：显示当前连接的这台桥（dsh-remote-bridge）的版本，并与
// 已发布的最新版本对比 —— 桥跑在主机侧，客户端不能替它升级，所以这里只做
// 「提醒」：主机上的桥有新版本时给一行提示。
//
// 事实来源：运行版本来自 `GET /api/v1/healthz` 的 pluginVersion；已发布版本
// 来自 Gitee/GitHub 的 latest release tag。取不到就显示「未知」，不误报。

/// 桥版本行：标题 + 当前运行版本 + 已发布最新版本；落后时给提醒。
class _BridgeVersionRow extends StatefulWidget {
  const _BridgeVersionRow({required this.colors, required this.baseUrl});

  final DsColors colors;

  /// 当前连接的桥地址（未连接时为空串）。
  final String baseUrl;

  @override
  State<_BridgeVersionRow> createState() => _BridgeVersionRowState();
}

class _BridgeVersionRowState extends State<_BridgeVersionRow> {
  String? _running; // 运行中的桥版本；null = 未知/还没读到
  String? _latest; // 已发布的最新版本；null = 拉不到
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _BridgeVersionRow old) {
    super.didUpdateWidget(old);
    if (old.baseUrl != widget.baseUrl) _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() => _loading = true);
    final running = widget.baseUrl.isEmpty
        ? null
        : await fetchRunningBridgeVersion(widget.baseUrl);
    final latest = await fetchLatestBridgeVersion();
    if (!mounted) return;
    setState(() {
      _running = running;
      _latest = latest;
      _loading = false;
    });
  }

  bool get _outdated =>
      _running != null &&
      _latest != null &&
      isBridgeOutdated(running: _running!, latest: _latest!);

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final running = _running ?? L10n.tr('settings.s207');
    final latest = _latest ?? L10n.tr('settings.s207');
    final subtitle = _outdated
        ? L10n.tr('settings.s208', {'running': running, 'latest': latest})
        : L10n.tr('settings.s209', {'running': running, 'latest': latest});
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _InfoRow(
          colors: c,
          icon: Icons.cable_outlined,
          title: L10n.tr('settings.s210'),
          subtitle: subtitle,
        ),
        if (_outdated)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.settingsCardPadH,
              vertical: DsSpacing.settingsCardPadV,
            ),
            child: _WarningBanner(
              colors: c,
              text:
                  L10n.tr('settings.s211', {
                    'latest': latest,
                    'running': running,
                  }) +
                  L10n.tr('settings.s212'),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.settingsCardPadH,
            vertical: DsSpacing.settingsCardPadV,
          ),
          child: _ActionRow(
            colors: c,
            icon: Icons.refresh_outlined,
            title: _loading
                ? L10n.tr('settings.s213')
                : L10n.tr('settings.s214'),
            subtitle: L10n.tr('settings.s215'),
            onTap: _loading ? () {} : _load,
          ),
        ),
      ],
    );
  }
}
