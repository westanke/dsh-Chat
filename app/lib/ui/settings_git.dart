part of 'settings_page.dart';


/// 设置页「Git 仓库」分区（LOCAL-01，能力位 `git-v1`）。
///
/// 事实来源：dsh-remote-bridge `src/host/git-service.ts` / `src/host/ws-git.ts`，
/// 协议层在 `bridge/git_frames.dart`。工作区必须从 `gateway.workspaces()` 选，
/// 绝不手填宿主绝对路径；所有写操作都是封闭动词，由桥做授权根与路径安全校验。
/// 老桥无 `git-v1` 时只显示说明，不给点了会报错的按钮。
class _GitSection extends StatefulWidget {
  const _GitSection({required this.colors, required this.gateway});

  final DsColors colors;
  final GatewayClient? gateway;

  @override
  State<_GitSection> createState() => _GitSectionState();
}

class _GitSectionState extends State<_GitSection> {
  List<DshWorkspace> _workspaces = const [];
  String? _workspaceId;
  GitRepoInfo? _repo;
  Map<String, dynamic>? _status;
  String? _error;
  bool _loading = false;
  bool _busy = false;
  final TextEditingController _message = TextEditingController();
  final TextEditingController _branch = TextEditingController();

  GatewayClient? get _gw => widget.gateway;
  bool get _enabled => _gw != null && _gw!.hasCapability(gitCapability);

  @override
  void initState() {
    super.initState();
    unawaited(_loadWorkspaces());
  }

  @override
  void dispose() {
    _message.dispose();
    _branch.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_GitSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gateway != widget.gateway) {
      setState(() {
        _repo = null;
        _status = null;
        _workspaceId = null;
      });
      unawaited(_loadWorkspaces());
    }
  }

  Future<void> _loadWorkspaces() async {
    final gw = _gw;
    if (gw == null || !gw.hasCapability(gitCapability)) return;
    setState(() { _loading = true; _error = null; });
    try {
      final list = await gw.workspaces();
      if (!mounted) return;
      setState(() {
        _workspaces = list;
        _loading = false;
        if (_workspaceId == null && list.isNotEmpty) _workspaceId = list.first.id;
      });
      if (_workspaceId != null) unawaited(_loadRepo());
    } on Object {
      if (!mounted) return;
      setState(() { _loading = false; _error = L10n.tr('git.error'); });
    }
  }

  Future<void> _loadRepo() async {
    final gw = _gw;
    final ws = _workspaceId;
    if (gw == null || ws == null) return;
    setState(() { _loading = true; _error = null; });
    try {
      final repo = await gw.gitRead('git-repo', workspaceId: ws);
      final status = await gw.gitRead('git-status', workspaceId: ws);
      if (!mounted) return;
      setState(() {
        _repo = GitRepoInfo.fromJson(repo);
        _status = status;
        _loading = false;
      });
    } on RequestException catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = e.message; });
    } on Object {
      if (!mounted) return;
      setState(() { _loading = false; _error = L10n.tr('git.error'); });
    }
  }

  Future<void> _run(Future<void> Function(GatewayClient gw, String ws) action) async {
    final gw = _gw;
    final ws = _workspaceId;
    if (gw == null || ws == null || _busy) return;
    setState(() { _busy = true; });
    try {
      await action(gw, ws);
      await _loadRepo();
      if (mounted) _toast(L10n.tr('git.ok'));
    } on RequestException catch (e) {
      if (mounted) _toast(e.message);
    } on Object {
      if (mounted) _toast(L10n.tr('git.fail'));
    } finally {
      if (mounted) setState(() { _busy = false; });
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  List<GitFileChange> _changes(String key) {
    final raw = _status?[key];
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map) GitFileChange.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Widget _row(String label, List<GitFileChange> changes, {required bool staged}) {
    final c = widget.colors;
    if (changes.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: DsSpacing.liGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(label, style: DsTypography.small.copyWith(color: c.labelSecondary)),
          for (final item in changes)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '${item.path}${item.binary ? ' · binary' : ' (+${item.additions}/-${item.deletions})'}',
                style: DsTypography.small.copyWith(color: c.labelPrimary),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    if (!_enabled) {
      return _InfoRow(
        colors: c,
        icon: Icons.code_outlined,
        title: L10n.tr('git.sectionTitle'),
        subtitle: L10n.tr('git.empty'),
      );
    }
    final staged = _changes('staged');
    final unstaged = _changes('unstaged');
    final untracked = _changes('untracked');
    final repo = _repo;
    return _Section(
      colors: c,
      title: L10n.tr('git.sectionTitle'),
      children: <Widget>[
        if (_workspaces.isEmpty)
          _InfoRow(
            colors: c,
            icon: Icons.folder_outlined,
            title: L10n.tr('git.pickWorkspace'),
            subtitle: '',
          )
        else
          Padding(
            padding: const EdgeInsets.only(bottom: DsSpacing.liGap),
            child: DropdownButtonFormField<String>(
              initialValue: _workspaceId,
              decoration: InputDecoration(
                labelText: L10n.tr('git.pickWorkspace'),
                border: const OutlineInputBorder(),
              ),
              items: [
                for (final ws in _workspaces)
                  DropdownMenuItem<String>(value: ws.id, child: Text(ws.title)),
              ],
              onChanged: _busy ? null : (value) {
                if (value == null || value == _workspaceId) return;
                setState(() { _workspaceId = value; _repo = null; _status = null; });
                unawaited(_loadRepo());
              },
            ),
          ),
        if (_loading && repo == null)
          _InfoRow(colors: c, icon: Icons.sync, title: L10n.tr('git.loading'), subtitle: '')
        else if (_error != null && repo == null)
          _ActionRow(
            colors: c,
            icon: Icons.error_outline,
            title: L10n.tr('git.error'),
            subtitle: _error!,
            onTap: () => unawaited(_loadRepo()),
          )
        else if (repo != null) ...<Widget>[
          Text(
            '${repo.name} · ${L10n.tr('git.branch')} ${repo.branch}',
            style: DsTypography.base.copyWith(color: c.labelPrimary),
          ),
          Text(
            L10n.tr('git.dirty', {'n': repo.dirtyCount}),
            style: DsTypography.small.copyWith(color: c.labelTertiary),
          ),
          _row(L10n.tr('git.staged', {'n': staged.length}), staged, staged: true),
          _row(L10n.tr('git.unstaged', {'n': unstaged.length}), unstaged, staged: false),
          _row(L10n.tr('git.untracked', {'n': untracked.length}), untracked, staged: false),
          const SizedBox(height: DsSpacing.liGap),
          Wrap(
            spacing: DsSpacing.liGap,
            children: <Widget>[
              TextButton(
                onPressed: _busy ? null : () => _run((gw, ws) => gw.gitStage('git-stage', workspaceId: ws, all: true)),
                child: Text(L10n.tr('git.stageAll')),
              ),
              TextButton(
                onPressed: _busy ? null : () => _run((gw, ws) => gw.gitStage('git-unstage', workspaceId: ws, all: true)),
                child: Text(L10n.tr('git.unstageAll')),
              ),
              TextButton(
                onPressed: _busy || repo.upstream == null ? null : () => _run((gw, ws) => gw.gitPush(ws)),
                child: Text(L10n.tr('git.push')),
              ),
            ],
          ),
          TextField(
            controller: _message,
            decoration: InputDecoration(
              labelText: L10n.tr('git.commitMsg'),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: DsSpacing.liGap),
          Wrap(
            spacing: DsSpacing.liGap,
            children: <Widget>[
              FilledButton(
                onPressed: _busy || _message.text.trim().isEmpty
                    ? null
                    : () => _run((gw, ws) => gw.gitCommit(ws, _message.text.trim())),
                child: Text(L10n.tr('git.commit')),
              ),
            ],
          ),
          const SizedBox(height: DsSpacing.liGap),
          TextField(
            controller: _branch,
            decoration: InputDecoration(
              labelText: L10n.tr('git.branchInput'),
              border: const OutlineInputBorder(),
            ),
          ),
          TextButton(
            onPressed: _busy || _branch.text.trim().isEmpty
                ? null
                : () => _run((gw, ws) => gw.gitCheckout(ws, _branch.text.trim())),
            child: Text(L10n.tr('git.checkout')),
          ),
        ],
      ],
    );
  }
}
