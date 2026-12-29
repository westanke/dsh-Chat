part of 'settings_page.dart';

// ---------- 桥版本 ----------
//
// 2026-11-30 新增：显示当前连接的这台桥（dsh-remote-bridge）的版本，并与
// 已发布的最新版本对比 —— 桥跑在主机侧，客户端不能替它升级，所以这里只做
// 「提醒」：主机上的桥有新版本时给一行提示。
//
// 事实来源：运行版本来自 `GET /api/v1/healthz` 的 pluginVersion；已发布版本
// 来自 Gitee/GitHub 的 latest release tag。取不到就显示「未知」，不误报。
//
// 2026-12-13 增补（issue IL2EUA）：桥 2.29.0 起要求内核 >= 0.3.0-rc.1，内核 0.2.x
// 必须留在桥 2.28.0。单看「运行 vs 最新」会把这个组合显示成一切正常，所以这里
// 再从 `host` 帧取 `dshVersion`，命中 `kernelTooOldForBridge` 时给回退提示。

/// 桥版本行：标题 + 当前运行版本 + 已发布最新版本；落后时给提醒。
class _BridgeVersionRow extends StatefulWidget {
  const _BridgeVersionRow({
    required this.colors,
    required this.baseUrl,
    this.gateway,
  });

  final DsColors colors;

  /// 当前连接的桥地址（未连接时为空串）。
  final String baseUrl;

  /// 已连接的网关；用于取 `host` 帧的 `dshVersion`（内核真值）。为 null 时不判定。
  final GatewayClient? gateway;

  @override
  State<_BridgeVersionRow> createState() => _BridgeVersionRowState();
}

class _BridgeVersionRowState extends State<_BridgeVersionRow> {
  String? _running; // 运行中的桥版本；null = 未知/还没读到
  String? _latest; // 已发布的最新版本；null = 拉不到
  String? _kernel; // 主机上的 DSH 内核版本；null = 未知（老桥 dshVersion 为空）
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
    final kernel = await _fetchKernel();
    if (!mounted) return;
    setState(() {
      _running = running;
      _latest = latest;
      _kernel = kernel;
      _loading = false;
    });
  }

  /// 从 `host` 帧读内核版本。读不到（未连接 / 老桥 / 帧失败）回 null，
  /// 判定按「不知道就不提示」走，不猜。
  Future<String?> _fetchKernel() async {
    final gw = widget.gateway;
    if (gw == null) return null;
    try {
      final info = await gw.hostInfo();
      final v = info.dshVersion.trim();
      return v.isEmpty ? null : v;
    } on Exception {
      return null;
    }
  }

  bool get _outdated =>
      _running != null &&
      _latest != null &&
      isBridgeOutdated(running: _running!, latest: _latest!);

  /// 内核太旧（0.2.x）而桥已经要求 0.3.0-rc.1 —— 唯一会静默坏掉的组合。
  bool get _kernelTooOld =>
      _running != null &&
      _kernel != null &&
      kernelTooOldForBridge(kernel: _kernel!, bridge: _running!);

  /// 内核 0.4.0+ 而桥仍钉死 `<0.4.0` —— 会被内核预检拒绝，桥根本起不来。
  bool get _kernelTooNew =>
      _running != null &&
      _kernel != null &&
      kernelTooNewForBridge(kernel: _kernel!, bridge: _running!);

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
        if (_kernelTooOld)
          _WarningBanner(
            colors: c,
            title: L10n.tr('settings.s232'),
            text:
                L10n.tr('settings.s230', {'kernel': _kernel!, 'bridge': running}) +
                L10n.tr('settings.s231', {'fallback': lastBridgeForKernel02}),
          ),
        if (_kernelTooNew)
          _WarningBanner(
            colors: c,
            title: L10n.tr('settings.s235'),
            text:
                L10n.tr('settings.s233', {'kernel': _kernel!, 'bridge': running}) +
                L10n.tr('settings.s234', {'minBridge': firstBridgeSupportingKernel04}),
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
