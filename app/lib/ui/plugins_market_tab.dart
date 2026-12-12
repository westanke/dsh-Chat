/// 插件面板的「发现」页：搜插件市场、看条目详情（issue #9）。
///
/// 独立成库的理由是行数纪律：`plugins_panel.dart` 已经接近 500 行。
/// 本页只读（`pluginMarket/listIndexes` / `search` / `readEntryDetail`），
/// 安装入口留给「已安装」页已有的管理能力，避免两条路径各写一套安装逻辑。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/gateway.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'chat_state.dart';
import 'md_view.dart';
import 'window_class.dart';

/// 市场「发现」页。
///
/// 用法（接进插件面板顶部的分段切换）：
/// ```dart
/// PluginsMarketTab(state: widget.state, colors: widget.colors)
/// ```
class PluginsMarketTab extends StatefulWidget {
  const PluginsMarketTab({
    super.key,
    required this.state,
    required this.colors,
    this.center,
  });

  final ChatState state;
  final DsColors colors;

  /// 测试注入用；为空时按 [PluginsMarketTab.state] 的 gateway 创建。
  final PluginMarketCenter? center;

  @override
  State<PluginsMarketTab> createState() => _PluginsMarketTabState();
}

class _PluginsMarketTabState extends State<PluginsMarketTab> {
  late PluginMarketCenter _center;

  final TextEditingController _search = TextEditingController();
  Timer? _debounce;

  bool _loading = true;
  bool _unsupported = false;
  String? _error;

  List<MarketIndexSource> _indexes = const <MarketIndexSource>[];
  MarketIndexSource? _index;

  List<MarketEntry> _entries = const <MarketEntry>[];
  int _total = 0;
  int? _nextOffset;
  int _offset = 0;
  bool _moreLoading = false;

  /// 请求代次：搜索词/索引变化时丢弃过期应答。
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _center = widget.center ?? PluginMarketCenter(widget.state.gateway);
    _search.addListener(_onQueryChanged);
    if (_center.available) {
      unawaited(_loadIndexes());
    } else {
      _loading = false;
      _unsupported = true;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.removeListener(_onQueryChanged);
    _search.dispose();
    super.dispose();
  }

  /// 输入框每次变化都重置到第一页，但等 300ms 再发请求 —— 边打边发会把桥打满。
  void _onQueryChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) unawaited(_searchPage(reset: true));
    });
  }

  Future<void> _loadIndexes() async {
    if (!_center.available) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _unsupported = true;
      });
      return;
    }
    final seq = ++_request;
    setState(() {
      _loading = true;
      _unsupported = false;
      _error = null;
    });
    try {
      final indexes = await _center.listIndexes();
      if (!mounted || seq != _request) return;
      setState(() {
        _indexes = indexes;
        _loading = false;
        // 优先选可用的那条；全都不可用时也选中第一条，好让用户看到它的错误。
        _index =
            indexes.where((i) => i.usable).firstOrNull ??
            (indexes.isEmpty ? null : indexes.first);
      });
      if (_index != null && _index!.usable) {
        await _searchPage(reset: true);
      }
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
        _error = L10n.tr('ui-plugins.s56');
      });
    }
  }

  Future<void> _searchPage({bool reset = false}) async {
    final index = _index;
    if (index == null || !index.usable) return;
    final seq = ++_request;
    final offset = reset ? 0 : (_nextOffset ?? _offset);
    setState(() {
      if (reset) {
        _loading = true;
        _error = null;
      } else {
        _moreLoading = true;
      }
    });
    try {
      final page = await _center.search(
        index.url,
        text: _search.text,
        offset: offset,
      );
      if (!mounted || seq != _request) return;
      setState(() {
        _entries = reset
            ? page.entries
            : <MarketEntry>[..._entries, ...page.entries];
        _total = page.total;
        _offset = offset;
        _nextOffset = page.nextOffset;
        _loading = false;
        _moreLoading = false;
      });
    } on RequestException catch (e) {
      if (!mounted || seq != _request) return;
      setState(() {
        _loading = false;
        _moreLoading = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted || seq != _request) return;
      setState(() {
        _loading = false;
        _moreLoading = false;
        _error = L10n.tr('ui-plugins.s57');
      });
    }
  }

  void _pickIndex(MarketIndexSource index) {
    if (index.url == _index?.url) return;
    setState(() {
      _index = index;
      _entries = const <MarketEntry>[];
      _total = 0;
      _nextOffset = null;
    });
    if (index.usable) unawaited(_searchPage(reset: true));
  }

  Future<void> _openDetail(MarketEntry entry) async {
    final index = _index;
    if (index == null || entry.defaultVersion == null) return;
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
      builder: (_) => _MarketDetailSheet(
        entry: entry,
        colors: colors,
        load: () =>
            _center.readDetail(index.url, entry.name, entry.defaultVersion!),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    if (_unsupported) {
      return _messageBox(
        c,
        icon: Icons.storefront_outlined,
        title: L10n.tr('ui-plugins.s58'),
        body: L10n.tr('ui-plugins.s59'),
        retryLabel: L10n.tr('ui-plugins.s55'),
        onRetry: () => unawaited(_loadIndexes()),
      );
    }
    if (_error != null && _entries.isEmpty) {
      return _messageBox(
        c,
        icon: Icons.error_outline,
        title: L10n.tr('ui-plugins.s60'),
        body: _error!,
        retryLabel: L10n.tr('ui-plugins.s55'),
        onRetry: () => unawaited(_loadIndexes()),
      );
    }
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
    if (_indexes.isEmpty) {
      return _messageBox(
        c,
        icon: Icons.travel_explore_outlined,
        title: L10n.tr('ui-plugins.s61'),
        body: L10n.tr('ui-plugins.s62'),
        retryLabel: L10n.tr('ui-plugins.s63'),
        onRetry: () => unawaited(_loadIndexes()),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _searchField(c),
        if (_indexes.length > 1) ...<Widget>[
          const SizedBox(height: DsSpacing.liGap),
          _indexChips(c),
        ],
        if (_index != null && !_index!.usable) ...<Widget>[
          const SizedBox(height: DsSpacing.liGap),
          Text(
            L10n.tr('ui-plugins.s64', {
              'reason': _index!.error ?? L10n.tr('ui-plugins.s50'),
            }),
            style: DsTypography.small.copyWith(color: c.labelTertiary),
          ),
        ],
        const SizedBox(height: DsSpacing.liGap),
        if (_entries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: DsSpacing.blockGap),
            child: Text(
              _search.text.trim().isEmpty
                  ? L10n.tr('ui-plugins.s65')
                  : L10n.tr('ui-plugins.s66'),
              textAlign: TextAlign.center,
              style: DsTypography.small.copyWith(color: c.labelTertiary),
            ),
          )
        else ...<Widget>[
          Text(
            _search.text.trim().isEmpty
                ? L10n.tr('ui-plugins.s67', {'total': _total})
                : L10n.tr('ui-plugins.s68', {'total': _total}),
            style: DsTypography.small.copyWith(color: c.labelTertiary),
          ),
          for (var i = 0; i < _entries.length; i++) ...<Widget>[
            const SizedBox(height: DsSpacing.liGap),
            _MarketRow(
              entry: _entries[i],
              colors: c,
              onOpen: () => unawaited(_openDetail(_entries[i])),
            ),
          ],
          if (_nextOffset != null)
            Padding(
              padding: const EdgeInsets.only(top: DsSpacing.liGap),
              child: Center(
                child: _moreLoading
                    ? SizedBox(
                        width: DsSpacing.fabIconSize,
                        height: DsSpacing.fabIconSize,
                        child: CircularProgressIndicator(
                          strokeWidth: DsSpacing.quoteBarWidth,
                          color: c.brand,
                        ),
                      )
                    : TextButton(
                        onPressed: () => unawaited(_searchPage()),
                        child: Text(L10n.tr('ui-plugins.s69')),
                      ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _searchField(DsColors c) {
    return TextField(
      controller: _search,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => unawaited(_searchPage(reset: true)),
      style: DsTypography.base.copyWith(color: c.labelPrimary),
      decoration: InputDecoration(
        isDense: true,
        hintText: L10n.tr('ui-plugins.s70'),
        hintStyle: DsTypography.base.copyWith(color: c.labelTertiary),
        prefixIcon: Icon(
          Icons.search,
          size: DsSpacing.fabIconSize,
          color: c.labelTertiary,
        ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: DsSpacing.fabSize,
        ),
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                icon: Icon(
                  Icons.close,
                  size: DsSpacing.fabIconSize,
                  color: c.labelTertiary,
                ),
                onPressed: _search.clear,
              ),
        filled: true,
        fillColor: c.bgOverlay,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.nestedListGap,
          vertical: DsSpacing.liGap,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _indexChips(DsColors c) {
    return Wrap(
      spacing: DsSpacing.liGap,
      runSpacing: DsSpacing.liGap,
      children: <Widget>[
        for (final index in _indexes)
          ChoiceChip(
            label: Text(
              index.usable
                  ? index.label
                  : L10n.tr('ui-plugins.s71', {'label': index.label}),
              style: DsTypography.small.copyWith(
                color: index.url == _index?.url ? c.onBrand : c.labelSecondary,
              ),
            ),
            selected: index.url == _index?.url,
            onSelected: (_) => _pickIndex(index),
            visualDensity: VisualDensity.compact,
            backgroundColor: c.bgOverlay,
            selectedColor: c.brand,
            side: BorderSide.none,
            showCheckmark: false,
          ),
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

/// 市场里的一行。
class _MarketRow extends StatelessWidget {
  const _MarketRow({
    required this.entry,
    required this.colors,
    required this.onOpen,
  });

  final MarketEntry entry;
  final DsColors colors;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final installed = entry.installState == MarketInstallState.installed;
    final subtitle = entry.description ?? entry.author;
    return InkWell(
      onTap: entry.defaultVersion == null ? null : onOpen,
      borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: DsSpacing.liGap),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: DsSpacing.fabSize,
              height: DsSpacing.fabSize,
              child: Center(
                child: Icon(
                  Icons.extension_outlined,
                  size: DsSpacing.fabIconSize,
                  color: c.brand,
                ),
              ),
            ),
            const SizedBox(width: DsSpacing.nestedListGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.baseStrong.copyWith(
                      color: c.labelPrimary,
                    ),
                  ),
                  if (subtitle != null) ...<Widget>[
                    const SizedBox(height: DsSpacing.nestedListGap),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: DsTypography.small.copyWith(
                        color: c.labelTertiary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: DsSpacing.liGap),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                if (entry.defaultVersion != null)
                  Text(
                    'v${entry.defaultVersion}',
                    style: DsTypography.small.copyWith(color: c.labelTertiary),
                  ),
                if (entry.installState !=
                    MarketInstallState.unknown) ...<Widget>[
                  const SizedBox(height: DsSpacing.nestedListGap),
                  Text(
                    installed
                        ? L10n.tr('ui-plugins.s72')
                        : entry.installState.label,
                    style: DsTypography.small.copyWith(
                      color: installed ? c.labelTertiary : c.brand,
                    ),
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

/// 条目详情（Markdown）。没有 README 是常态，明确写出来而不是留白。
class _MarketDetailSheet extends StatefulWidget {
  const _MarketDetailSheet({
    required this.entry,
    required this.colors,
    required this.load,
  });

  final MarketEntry entry;
  final DsColors colors;
  final Future<String?> Function() load;

  @override
  State<_MarketDetailSheet> createState() => _MarketDetailSheetState();
}

class _MarketDetailSheetState extends State<_MarketDetailSheet> {
  String? _body;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    try {
      final body = await widget.load();
      if (!mounted) return;
      setState(() {
        _body = body;
        _loading = false;
      });
    } on RequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = L10n.tr('ui-plugins.s73');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final entry = widget.entry;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(DsSpacing.nestedListGap),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              entry.title,
              style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
            ),
            if (entry.name != entry.title) ...<Widget>[
              const SizedBox(height: DsSpacing.nestedListGap),
              Text(
                entry.name,
                style: DsTypography.small.copyWith(color: c.labelTertiary),
              ),
            ],
            const SizedBox(height: DsSpacing.liGap),
            Flexible(
              child: SingleChildScrollView(
                child: _body == null
                    ? Text(
                        _loading
                            ? L10n.tr('ui-plugins.s74')
                            : (_error ?? L10n.tr('ui-plugins.s75')),
                        style: DsTypography.small.copyWith(
                          color: c.labelTertiary,
                        ),
                      )
                    : DsMarkdownView(
                        text: _body!,
                        colors: c,
                        cwdOf: () => null,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
