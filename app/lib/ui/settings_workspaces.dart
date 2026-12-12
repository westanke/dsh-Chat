part of 'settings_page.dart';

/// 设置页「工作区」分区：列出桥上的工作区，可改名与注销。
///
/// 事实来源：dsh-remote-bridge `src/host/ws-sessions.ts`
/// （handleWorkspaceUpdate / handleWorkspaceDelete）与
/// `docs/project/API.md`；客户端封装在 `bridge/workspace_manage.dart`。
///
/// **注销不动磁盘**：桥的 `workspace-delete` 只注销工作区记录，目录与文件原样
/// 留在磁盘上。文案必须说清这件事——否则用户会以为点了就删文件。
class _WorkspacesSection extends StatefulWidget {
  const _WorkspacesSection({required this.colors, required this.gateway});

  final DsColors colors;
  final GatewayClient? gateway;

  @override
  State<_WorkspacesSection> createState() => _WorkspacesSectionState();
}

class _WorkspacesSectionState extends State<_WorkspacesSection> {
  List<DshWorkspace>? _items;
  String? _error;
  bool _loading = false;
  final Set<String> _busy = <String>{};

  GatewayClient? get _gw => widget.gateway;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_WorkspacesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 连接换了（重连到另一台桥）就重拉，别把上一台的列表留在屏上。
    if (oldWidget.gateway != widget.gateway) unawaited(_load());
  }

  Future<void> _load() async {
    final gw = _gw;
    if (gw == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await gw.workspaces();
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
      });
    } on RequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _error = L10n.tr('settings.s173');
        _loading = false;
      });
    }
  }

  Future<void> _rename(DshWorkspace ws) async {
    final gw = _gw;
    if (gw == null) return;
    // 控制器归对话框自己所有：`showDialog` 的 future 在 pop 那一刻就完成，
    // 那时弹窗还在退场动画里，此时 dispose 会让键盘收起引发的 rebuild 撞上
    // "A TextEditingController was used after being disposed"
    // （2026-12-12 鸿蒙真机整屏红块现场，见 queue_dock.dart 同款注释）。
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _WorkspaceRenameDialog(initial: ws.title),
    );
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty || trimmed == ws.title) return;
    setState(() => _busy.add(ws.id));
    try {
      // 用户点了「保存」就只认帧：失败要看见原因，不静默回落 REST。
      final updated = await gw.renameWorkspaceStrict(ws.id, trimmed);
      if (!mounted) return;
      setState(() {
        final list = _items;
        if (list != null) {
          final i = list.indexWhere((w) => w.id == ws.id);
          if (i >= 0) list[i] = updated;
        }
      });
      _toast(L10n.tr('settings.s176', {'title': updated.title}));
    } on RequestException catch (e) {
      if (mounted) _toast(e.message);
    } on Object {
      if (mounted) _toast(L10n.tr('settings.s177'));
    } finally {
      if (mounted) setState(() => _busy.remove(ws.id));
    }
  }

  Future<void> _delete(DshWorkspace ws) async {
    final gw = _gw;
    if (gw == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(L10n.tr('settings.s178', {'title': ws.title})),
        // 这句话是这条功能的安全边界：不写清楚，用户会当成「删文件夹」。
        content: Text(L10n.tr('settings.s179') + L10n.tr('settings.s180')),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(L10n.tr('settings.s76')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: widget.colors.settingsWarnFg,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(L10n.tr('settings.s181')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy.add(ws.id));
    try {
      await gw.deleteWorkspace(ws.id);
      if (!mounted) return;
      setState(() {
        _items?.removeWhere((w) => w.id == ws.id);
      });
      _toast(L10n.tr('settings.s182', {'title': ws.title}));
    } on RequestException catch (e) {
      if (mounted) _toast(e.message);
    } on Object {
      if (mounted) _toast(L10n.tr('settings.s183'));
    } finally {
      if (mounted) setState(() => _busy.remove(ws.id));
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final gw = _gw;
    // 判据必须与 `workspace_manage.dart` 的 `_requireWorkspaceManage` 同源：
    // 那是**能力位**，不是 `hello.frames` 里的帧名。用 `hasFrame` 判会让
    // 支持管理的桥也显示成只读（2026-12-11 真机踩到，桥 2.27.0）。
    final manageable =
        gw != null && gw.hasCapability(workspaceManageCapability);
    final items = _items;

    return _Section(
      colors: c,
      title: L10n.tr('settings.s184'),
      children: <Widget>[
        if (gw == null)
          _InfoRow(
            colors: c,
            icon: Icons.workspaces_outline,
            title: L10n.tr('settings.s2'),
            subtitle: L10n.tr('settings.s185'),
          )
        else if (_loading && items == null)
          _InfoRow(
            colors: c,
            icon: Icons.workspaces_outline,
            title: L10n.tr('settings.s186'),
            subtitle: '',
          )
        else if (_error != null)
          _ActionRow(
            colors: c,
            icon: Icons.error_outline,
            title: L10n.tr('settings.s187'),
            subtitle: _error!,
            onTap: () => unawaited(_load()),
          )
        else if (items == null || items.isEmpty)
          _InfoRow(
            colors: c,
            icon: Icons.workspaces_outline,
            title: L10n.tr('settings.s188'),
            subtitle: L10n.tr('settings.s189'),
          )
        else
          for (final ws in items)
            _WorkspaceRow(
              workspace: ws,
              colors: c,
              busy: _busy.contains(ws.id),
              // 老桥没有 workspace-manage-v1：只读展示，不给点了会报错的按钮。
              manageable: manageable,
              onRename: () => unawaited(_rename(ws)),
              onDelete: () => unawaited(_delete(ws)),
            ),
      ],
    );
  }
}

class _WorkspaceRow extends StatelessWidget {
  const _WorkspaceRow({
    required this.workspace,
    required this.colors,
    required this.busy,
    required this.manageable,
    required this.onRename,
    required this.onDelete,
  });

  final DshWorkspace workspace;
  final DsColors colors;
  final bool busy;
  final bool manageable;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final title = workspace.title.isEmpty
        ? L10n.tr('settings.s190')
        : workspace.title;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.nestedListGap,
        vertical: DsSpacing.settingsChipGap,
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.folder_outlined,
            size: DsSpacing.fabIconSize,
            color: c.labelTertiary,
          ),
          const SizedBox(width: DsSpacing.settingsIconGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.base.copyWith(color: c.labelPrimary),
                ),
                if (workspace.path.isNotEmpty)
                  Text(
                    workspace.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.caption.copyWith(
                      color: c.labelTertiary,
                    ),
                  ),
              ],
            ),
          ),
          if (manageable) ...<Widget>[
            IconButton(
              tooltip: L10n.tr('settings.s191'),
              onPressed: busy ? null : onRename,
              icon: Icon(
                Icons.edit_outlined,
                size: DsSpacing.fabIconSize,
                color: c.labelSecondary,
              ),
            ),
            IconButton(
              tooltip: L10n.tr('settings.s181'),
              onPressed: busy ? null : onDelete,
              icon: Icon(
                Icons.delete_outline,
                size: DsSpacing.fabIconSize,
                color: c.settingsWarnFg,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 重命名工作区的对话框：控制器由对话框自己持有（生命周期与 `TextField` 对齐）。
class _WorkspaceRenameDialog extends StatefulWidget {
  const _WorkspaceRenameDialog({required this.initial});

  final String initial;

  @override
  State<_WorkspaceRenameDialog> createState() => _WorkspaceRenameDialogState();
}

class _WorkspaceRenameDialogState extends State<_WorkspaceRenameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(L10n.tr('settings.s174')),
    content: TextField(
      controller: _controller,
      autofocus: true,
      decoration: InputDecoration(hintText: L10n.tr('settings.s175')),
      onSubmitted: (v) => Navigator.of(context).pop(v),
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(L10n.tr('settings.s76')),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(_controller.text),
        child: Text(L10n.tr('settings.s77')),
      ),
    ],
  );
}
