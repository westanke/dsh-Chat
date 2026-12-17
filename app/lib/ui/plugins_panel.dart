/// 会话信息面板里的「插件」页：列表、开关、安装、卸载与说明文档。
///
/// 不带 Scaffold / 弹层外壳，直接嵌进 `SessionInfoContent` 的滚动 Column；
/// 数据与错误文案全部由 [PluginCenter] 提供。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/gateway.dart';
import '../bridge/plugin_catalog.dart' show PluginRegistriesConfig;
import '../bridge/plugin_center.dart';
import '../bridge/settings_namespaces.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'chat_state.dart';
import 'plugin_install_sheet.dart';
import 'plugin_settings_page.dart';
import 'plugin_update_sheet.dart';
import 'plugins_exemptions_tab.dart';
import 'plugins_market_tab.dart';
import 'window_class.dart';

/// 插件管理面板。
///
/// 用法（接进 session_info_sheet 的插件 TAB）：
/// ```dart
/// PluginsPanel(state: widget.state, colors: widget.colors)
/// ```
class PluginsPanel extends StatefulWidget {
  const PluginsPanel({
    super.key,
    required this.state,
    required this.colors,
    this.center,
  });

  final ChatState state;
  final DsColors colors;

  /// 测试注入用；为空时用 [ChatState.gateway] 创建 [PluginCenter]。
  final PluginCenter? center;

  @override
  State<PluginsPanel> createState() => _PluginsPanelState();
}

class _PluginsPanelState extends State<PluginsPanel> {
  late PluginCenter _center;
  bool _loading = true;
  bool _unsupported = false;
  String? _error;
  List<PluginBundle> _plugins = const <PluginBundle>[];

  /// 正在切换开关的插件（内核 bundle name），用于防连点。
  final Set<String> _busy = <String>{};

  /// 正在切换的组件 entryId（与整包 `_busy` 分开，两者互不阻塞）。
  final Set<String> _entryBusy = <String>{};

  /// 请求序号：重试时丢弃过期应答。
  int _request = 0;

  /// 顶部分段：0 = 已安装，1 = 发现（issue #9），2 = 豁免（版本豁免，2026-12-11）。
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _center = widget.center ?? PluginCenter(widget.state.gateway);
    if (_center.available) {
      unawaited(_load());
    } else {
      _loading = false;
      _unsupported = true;
    }
  }

  Future<void> _load() async {
    final seq = ++_request;
    if (!_center.available) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _unsupported = true;
        _error = null;
        _plugins = const <PluginBundle>[];
      });
      return;
    }
    setState(() {
      _loading = true;
      _unsupported = false;
      _error = null;
    });
    try {
      final plugins = await _center.listPlugins();
      if (!mounted || seq != _request) return;
      setState(() {
        _plugins = plugins;
        _loading = false;
      });
    } on RequestException catch (e) {
      if (!mounted || seq != _request) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted || seq != _request) return;
      setState(() {
        _loading = false;
        _error = L10n.tr('ui-plugins.s104');
      });
    }
  }

  Future<void> _toggle(PluginBundle bundle, bool enabled) async {
    if (_busy.contains(bundle.id)) return;
    setState(() => _busy.add(bundle.id));
    try {
      final effective = await _center.setPluginEnabled(bundle.id, enabled);
      if (!mounted) return;
      setState(() {
        _plugins = <PluginBundle>[
          for (final plugin in _plugins)
            if (plugin.id == bundle.id)
              plugin.copyWith(enabled: effective)
            else
              plugin,
        ];
      });
    } on RequestException catch (e) {
      if (!mounted) return;
      _toast(e.message);
    } catch (_) {
      if (!mounted) return;
      _toast(L10n.tr('ui-plugins.s105'));
    } finally {
      if (mounted) setState(() => _busy.remove(bundle.id));
    }
  }

  Future<void> _openDetail(PluginBundle bundle) async {
    final colors = widget.colors;
    await showModalBottomSheet<void>(
      context: context,
      constraints: modalSheetConstraints(context),
      backgroundColor: colors.bgLayer1,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(DsSpacing.settingsCardRadius),
        ),
      ),
      builder: (_) => _PluginDetailSheet(
        bundle: bundle,
        detail: _center.pluginDetail(bundle.id),
        registries: bundle.updateAvailable
            ? _center.registries()
            : Future<PluginRegistriesConfig>.value(
                PluginRegistriesConfig.fromJson(const <String, dynamic>{}),
              ),
        colors: colors,
        onEntryToggle: bundle.manageable
            ? (entry, enabled) =>
                  unawaited(_toggleEntry(bundle, entry, enabled))
            : null,
        busyEntries: _entryBusy,
        onUpdate: bundle.manageable
            ? () async {
                final navigator = Navigator.of(context);
                final updated = await showPluginUpdateSheet(
                  context,
                  center: _center,
                  bundle: bundle,
                  colors: colors,
                );
                if (updated) {
                  // 更新成功：关掉详情并重拉列表（版本号要变）。
                  navigator.pop();
                  if (mounted) await _load();
                }
              }
            : null,
      ),
    );
  }

  /// 「添加插件」：走预检 → 安装 → 轮询进度的完整流程。
  ///
  /// [initialSpec] 用于官方可选插件（内核给了 `installTarget`）：预填并直接预检。
  Future<void> _openInstall({String initialSpec = ''}) async {
    final installed = await showPluginInstallSheet(
      context,
      center: _center,
      colors: widget.colors,
      initialSpec: initialSpec,
    );
    if (installed && mounted) await _load();
  }

  /// 「插件配置」入口是否可用：读帧的能力位 + 设置写权限都齐了才给。
  bool get _settingsEntryAvailable {
    final gateway = widget.state.gateway;
    return gateway.settingsNamespacesAvailable &&
        gateway.settingsWriteAvailable;
  }

  /// 打开插件配置页（读写均走 `/ws/mobile` 帧）。
  Future<void> _openSettings() async {
    await showPluginSettingsPage(
      context,
      gateway: widget.state.gateway,
      colors: widget.colors,
    );
  }

  /// 卸载前二次确认：内核的卸载不可撤销，且会立刻停掉插件提供的功能。
  Future<void> _confirmRemove(PluginBundle bundle) async {
    final c = widget.colors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: c.bgLayer1,
        title: Text(L10n.tr('ui-plugins.s106', {'name': bundle.displayTitle})),
        content: Text(
          L10n.tr('ui-plugins.s107'),
          style: DsTypography.small.copyWith(color: c.labelSecondary),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(L10n.tr('ui-plugins.s108')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(L10n.tr('ui-plugins.s109')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _busy.add(bundle.id));
    try {
      final change = await _center.remove(bundle.id);
      if (!mounted) return;
      // restart-required 也算卸掉了：宿主下次启动才换包，但列表里不该再留着。
      setState(() {
        _plugins = <PluginBundle>[
          for (final plugin in _plugins)
            if (plugin.id != bundle.id) plugin,
        ];
      });
      if (change.restartReason != null) {
        _toast(L10n.tr('ui-plugins.s110'));
      }
    } on RequestException catch (e) {
      if (!mounted) return;
      _toast(e.message);
    } catch (_) {
      if (!mounted) return;
      _toast(L10n.tr('ui-plugins.s111'));
    } finally {
      if (mounted) setState(() => _busy.remove(bundle.id));
    }
  }

  /// 切换**单个组件**（内核 `setPluginEnabled`，id 是 loader entry id）。
  ///
  /// 内核只对「这一行恰好由一个活跃条目承载」的情况放行，否则 `entryId` 为空
  /// ——那行不给开关，避免点了才报错。
  Future<void> _toggleEntry(
    PluginBundle bundle,
    PluginEntry entry,
    bool enabled,
  ) async {
    if (entry.entryId.isEmpty || _entryBusy.contains(entry.entryId)) return;
    setState(() => _entryBusy.add(entry.entryId));
    try {
      await _center.setEntryEnabled(entry.entryId, enabled);
      if (!mounted) return;
      _toast(
        enabled
            ? L10n.tr('ui-plugins.s112', {'name': entry.label})
            : L10n.tr('ui-plugins.s198', {'name': entry.label}),
      );
    } on RequestException catch (e) {
      if (!mounted) return;
      _toast(e.message);
    } catch (_) {
      if (!mounted) return;
      _toast(L10n.tr('ui-plugins.s113'));
    } finally {
      if (mounted) setState(() => _entryBusy.remove(entry.entryId));
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _segmented(c),
        const SizedBox(height: DsSpacing.liGap),
        if (_tab == 0)
          _installedBody(c)
        else if (_tab == 1)
          _marketBody()
        else
          PluginsExemptionsTab(center: _center, colors: c),
      ],
    );
  }

  /// 「已安装 / 发现」分段。两个页签互相独立，切换不重建另一侧的状态。
  Widget _segmented(DsColors c) {
    Widget item(int index, String label) {
      final selected = _tab == index;
      return Expanded(
        child: InkWell(
          onTap: selected ? null : () => setState(() => _tab = index),
          borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
          child: Container(
            height: DsSpacing.fabSize,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? c.bgOverlay : null,
              borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
            ),
            child: Text(
              label,
              style: DsTypography.baseStrong.copyWith(
                color: selected ? c.labelPrimary : c.labelTertiary,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(DsSpacing.nestedListGap),
      decoration: BoxDecoration(
        color: c.bgOverlay.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      ),
      child: Row(
        children: <Widget>[
          item(0, L10n.tr('ui-plugins.s72')),
          item(1, L10n.tr('ui-plugins.s114')),
          item(2, L10n.tr('ui-plugins.s115')),
        ],
      ),
    );
  }

  /// 「发现」页自己管加载与错误，面板这边不介入。
  Widget _marketBody() {
    return PluginsMarketTab(state: widget.state, colors: widget.colors);
  }

  Widget _installedBody(DsColors c) {
    if (_loading) {
      return SizedBox(
        height: DsSpacing.settingsRowMinHeight * 2,
        child: Center(
          child: SizedBox(
            width: DsSpacing.fabIconSize,
            height: DsSpacing.fabIconSize,
            child: CircularProgressIndicator(
              strokeWidth: DsSpacing.quoteBarWidth,
              color: c.brand,
            ),
          ),
        ),
      );
    }
    if (_unsupported) {
      return _messageBox(
        c,
        icon: Icons.extension_off_outlined,
        title: L10n.tr('ui-plugins.s116'),
        body: L10n.tr('ui-plugins.s117'),
        retryLabel: L10n.tr('ui-plugins.s55'),
        onRetry: () => unawaited(_load()),
      );
    }
    if (_error != null) {
      return _messageBox(
        c,
        icon: Icons.error_outline,
        title: L10n.tr('ui-plugins.s118'),
        body: _error!,
        retryLabel: L10n.tr('ui-plugins.s55'),
        onRetry: () => unawaited(_load()),
      );
    }
    if (_plugins.isEmpty) {
      return _messageBox(
        c,
        icon: Icons.extension_outlined,
        title: L10n.tr('ui-plugins.s119'),
        body: L10n.tr('ui-plugins.s120'),
        retryLabel: L10n.tr('ui-plugins.s63'),
        onRetry: () => unawaited(_load()),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (_center.usedInventoryFallback)
          Padding(
            padding: const EdgeInsets.only(bottom: DsSpacing.liGap),
            child: Text(
              L10n.tr('ui-plugins.s225'),
              style: DsTypography.small.copyWith(color: c.labelTertiary),
            ),
          ),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                L10n.tr('ui-plugins.s121', {'count': _plugins.length}),
                style: DsTypography.small.copyWith(color: c.labelTertiary),
              ),
            ),
            if (_settingsEntryAvailable)
              TextButton.icon(
                onPressed: () => unawaited(_openSettings()),
                icon: const Icon(Icons.tune, size: DsSpacing.fabIconSize),
                label: Text(L10n.tr('ui-plugins.s211')),
              ),
            if (!_center.usedInventoryFallback)
              TextButton.icon(
                onPressed: () => unawaited(_openInstall()),
                icon: const Icon(Icons.add, size: DsSpacing.fabIconSize),
                label: Text(L10n.tr('ui-plugins.s122')),
              ),
          ],
        ),
        for (var i = 0; i < _plugins.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: DsSpacing.liGap),
          _PluginRow(
            bundle: _plugins[i],
            colors: c,
            busy: _busy.contains(_plugins[i].id),
            onOpen: () => unawaited(_openDetail(_plugins[i])),
            onToggle: (value) => unawaited(_toggle(_plugins[i], value)),
            onRemove: () => unawaited(_confirmRemove(_plugins[i])),
            onInstall: () =>
                unawaited(_openInstall(initialSpec: _plugins[i].installTarget)),
          ),
        ],
      ],
    );
  }

  Widget _messageBox(
    DsColors c, {
    required IconData icon,
    required String title,
    required String body,
    required String retryLabel,
    required VoidCallback onRetry,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.blockGap),
      child: Column(
        children: <Widget>[
          Icon(icon, size: DsSpacing.fabSize, color: c.labelTertiary),
          const SizedBox(height: DsSpacing.liGap),
          Text(
            title,
            textAlign: TextAlign.center,
            style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
          ),
          const SizedBox(height: DsSpacing.nestedListGap),
          Text(
            body,
            textAlign: TextAlign.center,
            style: DsTypography.small.copyWith(color: c.labelTertiary),
          ),
          const SizedBox(height: DsSpacing.liGap),
          TextButton(onPressed: onRetry, child: Text(retryLabel)),
        ],
      ),
    );
  }
}

class _PluginRow extends StatelessWidget {
  const _PluginRow({
    required this.bundle,
    required this.colors,
    required this.busy,
    required this.onOpen,
    required this.onToggle,
    required this.onRemove,
    required this.onInstall,
  });

  final PluginBundle bundle;
  final DsColors colors;
  final bool busy;
  final VoidCallback onOpen;
  final ValueChanged<bool> onToggle;
  final VoidCallback onRemove;

  /// 官方可选插件（未安装）的安装入口。
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final note = _bundleNote(bundle);
    return ListTile(
      onTap: onOpen,
      tileColor: c.settingsSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      ),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsCardPadH,
      ),
      minVerticalPadding: DsSpacing.settingsCardPadV,
      // 名称独占整行：窄侧栏（288dp）里版本号/徽标与名称同排会把
      // 长包名（@deepseek-ai/... 无空格不可断行）挤成「@dee...」一个字都看不到
      // （真机反馈 2026-12-15）。名称给满宽再折两行，版本/徽标另起一行。
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            bundle.displayTitle,
            // 插件名称完整显示（真机反馈 2026-12-15「名称不全」）：
            // 名称本就不长，给宽松上限只为防病态超长文本撑爆卡片。
            maxLines: 6,
            style: DsTypography.base.copyWith(color: c.labelPrimary),
          ),
          if (bundle.version.isNotEmpty || bundle.official) ...<Widget>[
            const SizedBox(height: DsSpacing.drawerItemSubtitleGap),
            // 版本 + 官方徽标用 Wrap：窄侧栏（288dp）里「v0.3.0-rc.2」+ 徽标
            // 总宽会略微超过 title 可用宽度，用 Row 会触发 Flutter 红色
            // 「RIGHT OVERFLOWED BY 1.5 PIXELS」溢出条（真机 2026-12-15）。
            // Wrap 放不下时把徽标折到下一行，彻底消除溢出。
            Wrap(
              spacing: DsSpacing.settingsChipGap,
              runSpacing: DsSpacing.drawerItemSubtitleGap,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                if (bundle.version.isNotEmpty)
                  Text(
                    'v${bundle.version}',
                    style: DsTypography.caption
                        .copyWith(color: c.labelTertiary),
                  ),
                if (bundle.official) ...<Widget>[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: DsSpacing.settingsChipGap,
                      vertical: DsSpacing.drawerItemSubtitleGap,
                    ),
                    decoration: BoxDecoration(
                      color: c.chipSelectedBg,
                      borderRadius:
                          BorderRadius.circular(DsSpacing.settingsChipGap),
                    ),
                    child: Text(
                      L10n.tr('ui-plugins.s199'),
                      style: DsTypography.caption
                          .copyWith(color: c.chipSelectedFg),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
      // 开关 / 删除 / 安装按钮下沉到名称与描述下方的独立一行（真机反馈
      // 2026-12-16：右侧 trailing 占宽把长包名挤成「D…」「真…」）。名称与
      // 描述拿到整行宽度，操作自成一行、右对齐，窄侧栏也不挤压正文。
      subtitle: Padding(
        padding: const EdgeInsets.only(
          top: DsSpacing.drawerItemSubtitleGap,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (bundle.description.isNotEmpty)
              Text(
                bundle.description,
                // 描述完整显示（真机反馈 2026-12-15「介绍不全」）：
                // 不再截成两行带省略号；给宽松上限防异常超长元数据。
                maxLines: 12,
                style: DsTypography.small.copyWith(
                  color: c.labelTertiary,
                ),
              ),
            if (note != null)
              Text(
                note,
                maxLines: 8,
                style: DsTypography.caption.copyWith(
                  color: bundle.errorText.isEmpty
                      ? c.labelTertiary
                      : c.danger,
                ),
              ),
            const SizedBox(height: DsSpacing.liGap),
            Row(
              children: <Widget>[
                const Spacer(),
                if (bundle.installable)
                  FilledButton.tonal(
                    onPressed: busy ? null : onInstall,
                    child: Text(L10n.tr('ui-plugins.s200')),
                  )
                else ...<Widget>[
                  // 只读/需主机端管理的包不给卸载入口：内核会拒，界面不该给假承诺。
                  if (bundle.manageable)
                    IconButton(
                      tooltip: L10n.tr('ui-plugins.s109'),
                      onPressed: busy ? null : onRemove,
                      icon: Icon(
                        Icons.delete_outline,
                        size: DsSpacing.fabIconSize,
                        color: c.labelTertiary,
                      ),
                    ),
                  Switch(
                    value: bundle.enabled,
                    activeThumbColor: c.brand,
                    onChanged: busy || !bundle.manageable ? null : onToggle,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PluginDetailSheet extends StatelessWidget {
  const _PluginDetailSheet({
    required this.bundle,
    required this.detail,
    required this.registries,
    required this.colors,
    this.onUpdate,
    this.onEntryToggle,
    this.busyEntries = const <String>{},
  });

  final PluginBundle bundle;
  final Future<PluginDetail> detail;

  /// 插件源（`plugin-registries`）：内核的 `registry` / `fallbackRegistries` /
  /// `resolved`。只读展示 —— 改源是主机侧配置，手机上不给写。
  final Future<PluginRegistriesConfig> registries;
  final DsColors colors;

  /// 只读/需主机端管理的包不给更新入口（传 null 即隐藏）。
  final Future<void> Function()? onUpdate;

  /// 组件开关回调；为 null 时整块只读。
  final void Function(PluginEntry entry, bool enabled)? onEntryToggle;

  /// 正在切换的 entryId。
  final Set<String> busyEntries;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            DsSpacing.screenPad,
            DsSpacing.liGap,
            DsSpacing.screenPad,
            DsSpacing.blockGap,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    Icons.extension_outlined,
                    size: DsSpacing.fabIconSize,
                    color: c.brand,
                  ),
                  const SizedBox(width: DsSpacing.settingsIconGap),
                  Expanded(
                    child: Text(
                      bundle.displayTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: DsTypography.h4.copyWith(color: c.labelPrimary),
                    ),
                  ),
                  IconButton(
                    tooltip: L10n.tr('ui-plugins.s123'),
                    icon: const Icon(Icons.close),
                    color: c.labelSecondary,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
              const SizedBox(height: DsSpacing.blockGap),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _field(
                      c,
                      L10n.tr('ui-plugins.s124'),
                      bundle.version.isEmpty
                          ? L10n.tr('ui-plugins.s50')
                          : bundle.version,
                    ),
                  ),
                  if (onUpdate != null)
                    TextButton(
                      onPressed: () => unawaited(onUpdate!()),
                      child: Text(L10n.tr('ui-plugins.s125')),
                    ),
                ],
              ),
              if (bundle.official)
                _field(
                  c,
                  L10n.tr('ui-plugins.s201'),
                  bundle.optional
                      ? L10n.tr('ui-plugins.s202')
                      : L10n.tr('ui-plugins.s203'),
                ),
              if (bundle.updateSource.isNotEmpty)
                _field(c, L10n.tr('ui-plugins.s204'), bundle.updateSource),
              if (bundle.description.isNotEmpty)
                _field(c, L10n.tr('ui-plugins.s126'), bundle.description),
              if (bundle.entries.isNotEmpty) ...<Widget>[
                const SizedBox(height: DsSpacing.liGap),
                Text(
                  L10n.tr('ui-plugins.s127'),
                  style: DsTypography.smallStrong.copyWith(
                    color: c.labelSecondary,
                  ),
                ),
                for (final entry in bundle.entries)
                  _EntryRow(
                    entry: entry,
                    colors: c,
                    busy: busyEntries.contains(entry.entryId),
                    onToggle: (value) => onEntryToggle?.call(entry, value),
                  ),
              ],
              if (bundle.hasPermissions)
                _field(
                  c,
                  L10n.tr('ui-plugins.s128'),
                  bundle.permissions.join('\n'),
                ),
              if (bundle.updateAvailable) ...<Widget>[
                const SizedBox(height: DsSpacing.liGap),
                Text(
                  L10n.tr('ui-plugins.s205'),
                  style: DsTypography.smallStrong.copyWith(
                    color: c.labelSecondary,
                  ),
                ),
                const SizedBox(height: DsSpacing.drawerItemSubtitleGap),
                _registryList(c),
              ],
              const SizedBox(height: DsSpacing.liGap),
              Text(
                L10n.tr('ui-plugins.s129'),
                style: DsTypography.smallStrong.copyWith(
                  color: c.labelSecondary,
                ),
              ),
              const SizedBox(height: DsSpacing.liGap),
              _doc(c),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(DsColors c, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpacing.liGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
          ),
          const SizedBox(height: DsSpacing.drawerItemSubtitleGap),
          Text(
            value,
            style: DsTypography.small.copyWith(color: c.labelPrimary),
          ),
        ],
      ),
    );
  }

  /// 只读插件源：显式源 + 回退源 + 最终解析到的源。
  Widget _registryList(DsColors c) {
    return FutureBuilder<PluginRegistriesConfig>(
      future: registries,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Text(
            L10n.tr('ui-plugins.s130'),
            style: DsTypography.small.copyWith(color: c.labelTertiary),
          );
        }
        final error = snapshot.error;
        if (error != null) {
          return Text(
            error is RequestException
                ? error.message
                : L10n.tr('ui-plugins.s206'),
            style: DsTypography.small.copyWith(color: c.settingsWarnFg),
          );
        }
        final config = snapshot.data;
        if (config == null) {
          return Text(
            L10n.tr('ui-plugins.s207'),
            style: DsTypography.small.copyWith(color: c.labelTertiary),
          );
        }
        final lines = <String>[
          if (config.registry != null)
            L10n.tr('ui-plugins.s208', {'url': config.registry!}),
          for (final url in config.fallbackRegistries)
            L10n.tr('ui-plugins.s209', {'url': url}),
          if (config.resolved != null)
            L10n.tr('ui-plugins.s210', {'url': config.resolved!}),
        ];
        if (lines.isEmpty) {
          return Text(
            L10n.tr('ui-plugins.s207'),
            style: DsTypography.small.copyWith(color: c.labelTertiary),
          );
        }
        return Text(
          lines.join('\n'),
          style: DsTypography.small.copyWith(color: c.labelPrimary),
        );
      },
    );
  }

  Widget _doc(DsColors c) {
    return FutureBuilder<PluginDetail>(
      future: detail,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Text(
            L10n.tr('ui-plugins.s130'),
            style: DsTypography.small.copyWith(color: c.labelTertiary),
          );
        }
        final error = snapshot.error;
        if (error != null) {
          final message = error is RequestException
              ? error.message
              : L10n.tr('ui-plugins.s131');
          return Text(
            message,
            style: DsTypography.small.copyWith(color: c.settingsWarnFg),
          );
        }
        final doc = snapshot.data;
        if (doc == null || !doc.hasMarkdown) {
          return Text(
            L10n.tr('ui-plugins.s132'),
            style: DsTypography.small.copyWith(color: c.labelTertiary),
          );
        }
        return Text(
          doc.markdown,
          style: DsTypography.small.copyWith(color: c.labelSecondary),
        );
      },
    );
  }
}

/// 行内状态注脚：内核报错 > 只读原因 > 缺失。
String? _bundleNote(PluginBundle bundle) {
  if (bundle.errorText.isNotEmpty) {
    return L10n.tr('ui-plugins.s133', {'error': bundle.errorText});
  }
  if (bundle.readOnlyReason.isNotEmpty) {
    return switch (bundle.readOnlyReason) {
      'management-required' => L10n.tr('ui-plugins.s134'),
      'unaddressable' => L10n.tr('ui-plugins.s135'),
      _ => bundle.readOnlyReason,
    };
  }
  if (bundle.availability == 'missing') return L10n.tr('ui-plugins.s136');
  return null;
}

/// 详情页里的一行组件：有 entryId 才能单独开关。
class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.entry,
    required this.colors,
    required this.busy,
    required this.onToggle,
  });

  final PluginEntry entry;
  final DsColors colors;
  final bool busy;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final switchable = entry.entryId.isNotEmpty;
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            entry.label,
            style: DsTypography.small.copyWith(color: c.labelPrimary),
          ),
        ),
        if (!switchable)
          Text(
            L10n.tr('ui-plugins.s137'),
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
          )
        else
          Switch(
            // 条目本身不带 enabled 字段；开关表达的是「可以单独控制」这件事，
            // 真实状态以宿主为准，切完 toast 反馈、重进详情看效果。
            value: true,
            activeThumbColor: c.brand,
            onChanged: busy ? null : (value) => onToggle(value),
          ),
      ],
    );
  }
}
