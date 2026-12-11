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
        _error = '读取工作区失败';
        _loading = false;
      });
    }
  }

  Future<void> _rename(DshWorkspace ws) async {
    final gw = _gw;
    if (gw == null) return;
    final controller = TextEditingController(text: ws.title);
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('重命名工作区'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '工作区名称'),
          onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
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
      _toast('已重命名为「${updated.title}」');
    } on RequestException catch (e) {
      if (mounted) _toast(e.message);
    } on Object {
      if (mounted) _toast('重命名失败，请重试');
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
        title: Text('注销「${ws.title}」？'),
        // 这句话是这条功能的安全边界：不写清楚，用户会当成「删文件夹」。
        content: const Text(
          '只从列表里移除这个工作区，磁盘上的目录和文件不会删除。\n'
          '该工作区下的会话会变成「未分组」。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: widget.colors.settingsWarnFg,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('注销'),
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
      _toast('已注销「${ws.title}」，磁盘目录保留');
    } on RequestException catch (e) {
      if (mounted) _toast(e.message);
    } on Object {
      if (mounted) _toast('注销失败，请重试');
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
      title: '工作区',
      children: <Widget>[
        if (gw == null)
          _InfoRow(
            colors: c,
            icon: Icons.workspaces_outline,
            title: '未连接',
            subtitle: '连接后此处列出桥上的工作区',
          )
        else if (_loading && items == null)
          _InfoRow(
            colors: c,
            icon: Icons.workspaces_outline,
            title: '正在读取…',
            subtitle: '',
          )
        else if (_error != null)
          _ActionRow(
            colors: c,
            icon: Icons.error_outline,
            title: '读取失败',
            subtitle: _error!,
            onTap: () => unawaited(_load()),
          )
        else if (items == null || items.isEmpty)
          _InfoRow(
            colors: c,
            icon: Icons.workspaces_outline,
            title: '还没有工作区',
            subtitle: '发第一条消息时会自动建一个手机工作区',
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
    final title = workspace.title.isEmpty ? '未命名工作区' : workspace.title;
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
              tooltip: '重命名',
              onPressed: busy ? null : onRename,
              icon: Icon(
                Icons.edit_outlined,
                size: DsSpacing.fabIconSize,
                color: c.labelSecondary,
              ),
            ),
            IconButton(
              tooltip: '注销',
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
