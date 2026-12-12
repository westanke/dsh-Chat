/// 检查新版本行（真机反馈 2026-11-04 第 9 项）。
/// 从 settings_sections.dart 拆出（宪法 §7 单文件 ≤500 行）；
/// part of settings_page.dart，共享 _appVersion/_Section/_ActionRow 私有成员。
part of 'settings_page.dart';

class _UpdateCheckRow extends StatefulWidget {
  const _UpdateCheckRow({required this.colors});

  final DsColors colors;

  @override
  State<_UpdateCheckRow> createState() => _UpdateCheckRowState();
}

class _UpdateCheckRowState extends State<_UpdateCheckRow> {
  bool _checking = false;
  String? _result; // 展示在 subtitle 的结果行
  ReleaseInfo? _latest; // 最近一次检查拿到的远端发布信息（有新版时用于下载）
  List<String> _changes = const []; // 「本次更新」变更清单（取不到就是空）
  String? _version; // 本机版本（运行时读构建注入，与「关于」页同源）
  Timer? _silentTimer; // 静默检查延迟；dispose 时取消（测试断言无 pending timer）

  @override
  void initState() {
    super.initState();
    _loadVersion();
    // 静默检查一次：只在「有新版」时打扰（应用打开后 1.5s）。
    _silentTimer = Timer(const Duration(milliseconds: 1500), _silentCheck);
  }

  Future<void> _loadVersion() async {
    final v = await DshPlatform.appVersion();
    if (mounted && v != null) setState(() => _version = v);
  }

  @override
  void dispose() {
    _silentTimer?.cancel();
    super.dispose();
  }

  Future<void> _silentCheck() async {
    if (!mounted || _checking) return;
    final cur = _currentVersionParts;
    if (cur == null) return; // 版本没读到，不比较也不打扰
    final rel = await _fetchQuiet();
    if (!mounted || rel == null) return;
    if (isNewerVersion(rel.versionParts, cur)) {
      final changes = await fetchReleaseChanges(rel.tag);
      if (!mounted) return;
      setState(() {
        _result = L10n.tr('settings.s137', {'tag': rel.tag});
        _changes = changes;
      });
    }
  }

  /// 本机语义化版本三段；版本未读到（读取失败/还没回来）返回 null，
  /// 更新检查跳过比较（不拿 0.0.0 误报「发现新版本」）。
  List<int>? get _currentVersionParts {
    final v = _version;
    if (v == null) return null;
    final parts = v.split('+').first.split('.');
    return [
      for (var i = 0; i < 3; i++)
        i < parts.length ? int.tryParse(parts[i]) ?? 0 : 0,
    ];
  }

  /// 拉最新发布信息；失败回 null（静默检查不打扰）。
  Future<ReleaseInfo?> _fetchQuiet() async {
    try {
      return await fetchLatestRelease();
    } on Exception {
      return null;
    }
  }

  Future<void> _check() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _result = null;
      _latest = null;
      _changes = const [];
    });
    try {
      final rel = await fetchLatestRelease();
      if (!mounted) return;
      final cur = _currentVersionParts;
      if (cur == null) {
        setState(() => _result = L10n.tr('settings.s138'));
      } else if (isNewerVersion(rel.versionParts, cur)) {
        final changes = await fetchReleaseChanges(rel.tag);
        if (!mounted) return;
        setState(() {
          _latest = rel;
          _changes = changes;
          _result = L10n.tr('settings.s139', {'tag': rel.tag});
        });
        await _showChangesDialog(rel, changes);
      } else {
        setState(() => _result = L10n.tr('settings.s140', {'tag': rel.tag}));
      }
    } on Exception {
      if (!mounted) return;
      setState(() => _result = L10n.tr('settings.s141'));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  /// 弹出「本次更新」变更清单：有新版时附「下载更新」按钮。
  Future<void> _showChangesDialog(ReleaseInfo rel, List<String> changes) async {
    final c = widget.colors;
    final download = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: c.settingsSurface,
        title: Text(
          L10n.tr('settings.s137', {'tag': rel.tag}),
          style: DsTypography.h4.copyWith(color: c.labelPrimary),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (changes.isEmpty)
                Text(
                  L10n.tr('settings.s142'),
                  style: DsTypography.caption.copyWith(color: c.labelTertiary),
                )
              else
                ReleaseChangesSection(colors: c, changes: changes),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              L10n.tr('settings.s143'),
              style: DsTypography.small.copyWith(color: c.labelSecondary),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              L10n.tr('settings.s144'),
              style: DsTypography.smallStrong.copyWith(color: c.brand),
            ),
          ),
        ],
      ),
    );
    if (download != true) return;
    if (!mounted) return;
    await _download(rel);
  }

  /// 下载新版 APK（系统下载器）+ 轮询进度 + 完成自动拉起安装
  /// （第二轮反馈 C：之前只回「已加入下载」，无进度、装不装成功无从判断）。
  ///
  /// 2026-11-25 三端口径：只有 Android 能自更新。鸿蒙（应用市场审核制）
  /// 与 iOS（App Store）只能提示用户去对应商店升级 —— 在这里明确说清，
  /// 不做「点了没反应」的黑洞。
  Future<void> _download(ReleaseInfo rel) async {
    if (!DshPlatform.supportsInAppUpdate) {
      setState(
        () => _result = L10n.tr('settings.s145', {
          'store': DshPlatform.updateStoreName,
        }),
      );
      return;
    }
    final id = await DshPlatform.downloadApk(rel.apkUrl, rel.apkName);
    if (!mounted) return;
    if (id <= 0) {
      setState(() => _result = L10n.tr('settings.s146'));
      return;
    }
    setState(() => _result = L10n.tr('settings.s147'));
    // 轮询 DownloadManager 状态：1s 间隔，进度更新 subtitle；完成后自动安装。
    // 不用 Timer.periodic 挂 dispose（测试断言无 pending timer），每轮 await
    // 后检查 mounted，页面关掉轮询自然停止。
    while (mounted) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted) return;
      final st = await DshPlatform.downloadStatus(id);
      if (!mounted) return;
      if (st == null) {
        setState(() => _result = L10n.tr('settings.s148'));
        return;
      }
      final status = st['status'] ?? 0;
      if (status == 8) {
        // STATUS_SUCCESSFUL → 拉起安装
        final launched = await DshPlatform.installApk(id);
        if (!mounted) return;
        setState(() {
          _result = launched
              ? L10n.tr('settings.s149')
              : L10n.tr('settings.s150', {'apk': rel.apkName});
        });
        return;
      }
      if (status == 16) {
        setState(() => _result = L10n.tr('settings.s151'));
        return;
      }
      final total = st['total'] ?? 0;
      final done = st['bytes'] ?? 0;
      final pct = total > 0 ? (done * 100 ~/ total) : null;
      setState(() {
        _result = pct != null
            ? L10n.tr('settings.s152', {'pct': pct})
            : L10n.tr('settings.s153', {'done': done ~/ 1024});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final result = _result;
    final hasNew =
        result != null && result.startsWith(L10n.tr('settings.s154'));
    final latest = _latest;
    // 鸿蒙/iOS 不能自更新：标题不写「点此下载」（点了也只能提示去商店）。
    final canDownload = DshPlatform.supportsInAppUpdate;
    final title = hasNew
        ? (canDownload
              ? result
              : L10n.tr('settings.s155', {
                  'result': result,
                  'store': DshPlatform.updateStoreName,
                }))
        : L10n.tr('settings.s156');
    return _ActionRow(
      colors: c,
      icon: _checking
          ? Icons.hourglass_empty
          : hasNew
          ? Icons.system_update_alt
          : Icons.update_outlined,
      title: title,
      subtitle: _checking
          ? L10n.tr('settings.s157')
          : result ??
                (L10n.tr('settings.s158', {'version': _version ?? '…'}) +
                    L10n.tr('settings.s159')),
      onTap: _checking
          ? () {}
          : hasNew && latest != null
          ? () => _showChangesDialog(latest, _changes)
          : _check,
    );
  }
}

// ---------- 断开连接 ----------

class _DisconnectSection extends StatelessWidget {
  const _DisconnectSection({required this.colors, required this.onDisconnect});

  final DsColors colors;
  final Future<void> Function() onDisconnect;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Padding(
      padding: const EdgeInsets.only(
        top: DsSpacing.settingsSectionGap,
        bottom: DsSpacing.settingsSectionGap,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton(
            onPressed: () => _confirm(context),
            style: OutlinedButton.styleFrom(
              foregroundColor: c.danger,
              side: BorderSide(color: c.danger),
              minimumSize: const Size.fromHeight(50),
              shape: const StadiumBorder(),
            ),
            child: Text(
              L10n.tr('settings.s160'),
              style: DsTypography.baseStrong.copyWith(color: c.danger),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            L10n.tr('settings.s161'),
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Future<void> _confirm(BuildContext context) async {
    final c = colors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: c.settingsSurface,
        title: Text(
          L10n.tr('settings.s162'),
          style: DsTypography.h4.copyWith(color: c.labelPrimary),
        ),
        content: Text(
          L10n.tr('settings.s163'),
          style: DsTypography.small.copyWith(color: c.labelSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              L10n.tr('settings.s76'),
              style: DsTypography.small.copyWith(color: c.labelPrimary),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              L10n.tr('settings.s164'),
              style: DsTypography.smallStrong.copyWith(color: c.danger),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await onDisconnect();
    if (context.mounted) Navigator.of(context).pop();
  }
}
