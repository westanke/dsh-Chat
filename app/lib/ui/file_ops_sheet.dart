/// 文件卡「⋯」操作面板：重命名 / 删除 / 回收站 / 复制路径 / 下载 / 上传。
///
/// 协议动作在 `file_ops_actions.dart`；本文件只做状态机与渲染，颜色与字号
/// 一律走 `DsColors` / `DsTypography` / `DsSpacing`。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/capabilities.dart';
import '../bridge/capability_gate.dart';
import '../bridge/files_models.dart';
import '../bridge/gateway.dart';
import '../bridge/platform.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'file_ops_actions.dart';

enum _Mode { menu, download, upload, trash }

/// 弹出文件操作面板；[onOpen]/[onShare] 由文件卡注入。
Future<void> showFileOpsSheet(
  BuildContext context, {
  required GatewayClient gateway,
  required DsColors colors,
  required String path,
  required String name,
  String? rootId,
  VoidCallback? onOpen,
  VoidCallback? onShare,
  VoidCallback? onChanged,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  backgroundColor: colors.bgLayer1,
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(
      top: Radius.circular(DsSpacing.bubbleRadius),
    ),
  ),
  builder: (_) => FileOpsSheet(
    gateway: gateway,
    colors: colors,
    path: path,
    name: name,
    rootId: rootId,
    onOpen: onOpen,
    onShare: onShare,
    onChanged: onChanged,
  ),
);

class FileOpsSheet extends StatefulWidget {
  const FileOpsSheet({
    super.key,
    required this.gateway,
    required this.colors,
    required this.path,
    required this.name,
    this.rootId,
    this.onOpen,
    this.onShare,
    this.onChanged,
  });

  final GatewayClient gateway;
  final DsColors colors;
  final String path;
  final String name;
  final String? rootId;
  final VoidCallback? onOpen;
  final VoidCallback? onShare;
  final VoidCallback? onChanged;

  @override
  State<FileOpsSheet> createState() => _FileOpsSheetState();
}

class _FileOpsSheetState extends State<FileOpsSheet> {
  _Mode _mode = _Mode.menu;
  bool _busy = false;
  bool _cancelling = false;
  bool _trashLoading = false;
  String? _notice;
  String? _error;
  String? _trashError;
  String? _restoringId;
  VoidCallback? _retry;
  String _name = '';
  double _frac = 0;
  int _sent = 0;
  int _total = 0;
  int _ci = 0;
  int _cn = 0;
  List<TrashEntry> _trash = const [];
  FileDownloadSession? _dl;
  FileUploadTask? _ul;

  DsColors get c => widget.colors;
  String get _sid => widget.gateway.subscribedSessionId ?? '';
  bool _can(String bit) => CapabilityGate.enabled(widget.gateway, bit);
  TextStyle get _title =>
      DsTypography.baseStrong.copyWith(color: c.labelPrimary);
  TextStyle get _text => DsTypography.base.copyWith(color: c.labelPrimary);
  TextStyle get _sub => DsTypography.small.copyWith(color: c.labelSecondary);
  TextStyle get _hint => DsTypography.small.copyWith(color: c.labelTertiary);

  @override
  void initState() {
    super.initState();
    _name = widget.name;
  }

  @override
  void dispose() {
    unawaited(_dl?.cancel() ?? Future<void>.value());
    unawaited(_ul?.cancel() ?? Future<void>.value());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.72,
      ),
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _header(),
            if (_error != null || _notice != null) _banner(),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_busy && _mode == _Mode.menu)
                      LinearProgressIndicator(
                        minHeight: 2,
                        color: c.brand,
                        backgroundColor: c.bgLayer2,
                      ),
                    _body(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(
      DsSpacing.screenPad,
      DsSpacing.screenPad,
      DsSpacing.screenPad,
      0,
    ),
    child: Row(
      children: [
        if (_mode != _Mode.menu)
          IconButton(
            onPressed: _busy ? null : () => setState(() => _mode = _Mode.menu),
            icon: Icon(
              Icons.arrow_back,
              size: DsSpacing.actionIconSize,
              color: c.labelSecondary,
            ),
          ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _title,
              ),
              Text(
                _name == widget.name
                    ? widget.path
                    : siblingWirePath(widget.path, _name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DsTypography.codeBlockLabel.copyWith(
                  color: c.labelTertiary,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: () => Navigator.pop(context),
          icon: Icon(
            Icons.close,
            size: DsSpacing.actionIconSize,
            color: c.labelTertiary,
          ),
        ),
      ],
    ),
  );

  Widget _banner() {
    final error = _error != null;
    return Container(
      margin: const EdgeInsets.fromLTRB(
        DsSpacing.screenPad,
        DsSpacing.screenPad,
        DsSpacing.screenPad,
        0,
      ),
      padding: const EdgeInsets.all(DsSpacing.codeBlockPad),
      decoration: BoxDecoration(
        color: c.bgLayer2,
        borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
        border: Border.all(color: c.borderL2),
      ),
      child: Row(
        children: [
          if (error)
            Icon(
              Icons.error_outline,
              size: DsSpacing.actionIconSize,
              color: c.danger,
            ),
          if (error) const SizedBox(width: DsSpacing.actionIconGap),
          Expanded(
            child: Text(_error ?? _notice!, style: error ? _sub : _hint),
          ),
          if (error && _retry != null)
            TextButton(
              onPressed: _busy ? null : _retry,
              style: TextButton.styleFrom(foregroundColor: c.brand),
              child: Text(L10n.tr('ui-misc.s68')),
            ),
        ],
      ),
    );
  }

  Widget _body() => switch (_mode) {
    _Mode.menu => _menu(),
    _Mode.download => _transfer(),
    _Mode.upload => _transfer(),
    _Mode.trash => _trashView(),
  };

  Widget _menu() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (widget.onOpen != null)
        _tile(Icons.open_in_new, L10n.tr('ui-misc.s69'), () {
          Navigator.pop(context);
          widget.onOpen!();
        }),
      _tile(Icons.link, L10n.tr('ui-misc.s70'), _copy),
      if (widget.onShare != null)
        _tile(Icons.ios_share, L10n.tr('ui-misc.s71'), () {
          Navigator.pop(context);
          widget.onShare!();
        }),
      if (_can(DsCapabilities.fileWrite))
        _tile(Icons.edit_outlined, L10n.tr('ui-misc.s72'), _rename),
      if (_can(DsCapabilities.fileWrite))
        _tile(
          Icons.delete_outline,
          L10n.tr('ui-misc.s73'),
          _delete,
          danger: true,
        ),
      if (_can(DsCapabilities.fileTrash))
        _tile(
          Icons.restore_from_trash_outlined,
          L10n.tr('ui-misc.s74'),
          _openTrash,
          sub: L10n.tr('ui-misc.s75'),
        ),
      if (_can(DsCapabilities.fileBrowse))
        _tile(
          Icons.download_outlined,
          L10n.tr('ui-misc.s76'),
          _startDownload,
          sub: L10n.tr('ui-misc.s77'),
        ),
      if (_can(DsCapabilities.attachmentChunkedUpload))
        _tile(
          Icons.upload_file_outlined,
          L10n.tr('ui-misc.s78'),
          _startUpload,
          sub: L10n.tr('ui-misc.s79'),
        ),
      const SizedBox(height: DsSpacing.blockGap),
    ],
  );

  Widget _tile(
    IconData icon,
    String title,
    VoidCallback? onTap, {
    String? sub,
    bool danger = false,
  }) => ListTile(
    enabled: !_busy,
    onTap: _busy ? null : onTap,
    leading: Icon(
      icon,
      size: DsSpacing.actionIconSize,
      color: danger ? c.danger : c.labelSecondary,
    ),
    title: Text(
      title,
      style: DsTypography.base.copyWith(
        color: danger ? c.danger : c.labelPrimary,
      ),
    ),
    subtitle: sub == null ? null : Text(sub, style: _hint),
    trailing: Icon(
      Icons.chevron_right,
      size: DsSpacing.actionIconSize,
      color: c.labelTertiary,
    ),
  );

  Widget _transfer() => Padding(
    padding: const EdgeInsets.all(DsSpacing.screenPad),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _mode == _Mode.upload
              ? L10n.tr('ui-misc.s80')
              : L10n.tr('ui-misc.s81'),
          style: _title,
        ),
        const SizedBox(height: DsSpacing.blockGap),
        ClipRRect(
          borderRadius: BorderRadius.circular(DsSpacing.quoteBarWidth),
          child: LinearProgressIndicator(
            value: _frac,
            minHeight: 6,
            color: c.brand,
            backgroundColor: c.bgLayer2,
          ),
        ),
        const SizedBox(height: DsSpacing.blockGap),
        Text(
          '${formatFileBytes(_sent)} / ${formatFileBytes(_total)}${_mode == _Mode.upload ? ' · 第 $_ci/$_cn 块' : ''}',
          style: _sub,
        ),
        const SizedBox(height: DsSpacing.blockGap),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: _cancelling ? null : _cancelTransfer,
            style: TextButton.styleFrom(foregroundColor: c.danger),
            child: Text(
              _cancelling ? L10n.tr('ui-misc.s82') : L10n.tr('ui-misc.s83'),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _trashView() {
    if (_trashLoading) {
      return const Padding(
        padding: EdgeInsets.all(DsSpacing.blockGap),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_trashError != null) {
      return Padding(
        padding: const EdgeInsets.all(DsSpacing.screenPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _trashError!,
              style: DsTypography.small.copyWith(color: c.danger),
            ),
            TextButton(
              onPressed: _openTrash,
              child: Text(L10n.tr('ui-misc.s68')),
            ),
          ],
        ),
      );
    }
    if (_trash.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(DsSpacing.blockGap),
        child: Text(L10n.tr('ui-misc.s84'), style: _hint),
      );
    }
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _trash.length,
      itemBuilder: (_, index) {
        final entry = _trash[index];
        return ListTile(
          title: Text(
            entry.path,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _text,
          ),
          subtitle: Text(
            '${_date(entry.deletedAt)} · ${formatFileBytes(entry.size)}',
            style: _hint,
          ),
          trailing: _restoringId == entry.trashId
              ? const SizedBox(
                  width: DsSpacing.actionIconSize,
                  height: DsSpacing.actionIconSize,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : TextButton(
                  onPressed: _busy ? null : () => _restore(entry),
                  child: Text(L10n.tr('ui-misc.s85')),
                ),
        );
      },
    );
  }

  String _date(DateTime time) =>
      '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.path));
    if (mounted) {
      setState(() {
        _notice = L10n.tr('ui-misc.s86');
        _error = null;
        _retry = null;
      });
    }
  }

  Future<void> _rename() async {
    if (_busy) return;
    final input = await _askName();
    if (!mounted || input == null) return;
    final name = input.trim();
    if (name.isEmpty || name == _name) return;
    if (!isValidFileName(name)) {
      _setError(L10n.tr('ui-misc.s87'), _rename);
      return;
    }
    _begin();
    try {
      await renameWorkspaceFile(
        gateway: widget.gateway,
        path: widget.path,
        newName: name,
        rootId: widget.rootId,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _name = name;
        _notice = L10n.tr('ui-misc.s88', {'name': name});
      });
      widget.onChanged?.call();
    } on Object catch (error) {
      _handle(error, _rename);
    }
  }

  Future<String?> _askName() => showDialog<String>(
    context: context,
    builder: (ctx) => _RenameDialog(colors: c, initial: _name),
  );

  Future<void> _delete() async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.bgLayer1,
        title: Text(L10n.tr('ui-misc.s89')),
        content: Text(L10n.tr('ui-misc.s90', {'name': _name})),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(L10n.tr('ui-misc.s83')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: c.danger),
            child: Text(L10n.tr('ui-misc.s91')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _begin();
    try {
      await deleteWorkspaceFile(
        gateway: widget.gateway,
        path: widget.path,
        rootId: widget.rootId,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice = L10n.tr('ui-misc.s92');
      });
      widget.onChanged?.call();
    } on Object catch (error) {
      _handle(error, _delete);
    }
  }

  Future<void> _openTrash() async {
    setState(() {
      _mode = _Mode.trash;
      _trashLoading = true;
      _trashError = null;
      _error = null;
      _notice = null;
      _retry = null;
    });
    try {
      final list = await listWorkspaceTrash(widget.gateway, limit: 50);
      if (!mounted) return;
      setState(() {
        _trash = list.entries;
        _trashLoading = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _trashLoading = false;
        _trashError = fileOpErrorMessage(error);
      });
    }
  }

  Future<void> _restore(TrashEntry entry) async {
    if (_busy) return;
    setState(() => _restoringId = entry.trashId);
    try {
      await restoreWorkspaceTrash(
        gateway: widget.gateway,
        trashId: entry.trashId,
      );
      if (!mounted) return;
      setState(() {
        _trash = _trash.where((item) => item.trashId != entry.trashId).toList();
        _restoringId = null;
        _notice = L10n.tr('ui-misc.s93', {'path': entry.path});
      });
      widget.onChanged?.call();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _restoringId = null;
        _trashError = fileOpErrorMessage(error);
      });
    }
  }

  Future<void> _startDownload() async {
    if (_sid.isEmpty) {
      _setError(L10n.tr('ui-misc.s94'), _startDownload);
      return;
    }
    if (_busy) return;
    _begin(_Mode.download);
    try {
      // 下载属于会话沙箱，桥只收会话根内相对路径；文件卡给的是绝对路径。
      final target = await resolveFileOpsTarget(widget.gateway, widget.path);
      final task = FileDownloadSession(
        gateway: widget.gateway,
        sessionId: _sid,
        path: target.path,
      );
      _dl = task;
      final result = await task.run(
        onProgress: (progress) {
          if (mounted) {
            setState(() {
              _frac = progress.fraction;
              _sent = progress.offset;
              _total = progress.total;
            });
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _frac = 1;
        _mode = _Mode.menu;
        _notice = L10n.tr('ui-misc.s95', {
          'size': formatFileBytes(result.bytes.length),
        });
      });
      final opened = await DshPlatform.openFile(
        name: result.name,
        bytes: result.bytes,
        mime: result.mimeType,
      );
      if (!opened) {
        await DshPlatform.shareFile(
          name: result.name,
          bytes: result.bytes,
          mime: result.mimeType,
        );
      }
    } on Object catch (error) {
      _handle(error, _startDownload);
    } finally {
      _dl = null;
    }
  }

  Future<void> _startUpload() async {
    if (_sid.isEmpty) {
      _setError(L10n.tr('ui-misc.s96'), _startUpload);
      return;
    }
    if (_busy) return;
    final picked = await DshPlatform.pickImage();
    if (!mounted || picked == null) return;
    final pickError = picked['error'];
    if (pickError != null && pickError.isNotEmpty) {
      _setError(pickError, _startUpload);
      return;
    }
    final localPath = picked['path'];
    if (localPath == null || localPath.isEmpty) {
      _setError(L10n.tr('ui-misc.s97'), _startUpload);
      return;
    }
    final fileName = (picked['name'] ?? '').isEmpty ? _name : picked['name']!;
    List<int> bytes;
    try {
      bytes = await File(localPath).readAsBytes();
    } on Object {
      _setError(L10n.tr('ui-misc.s98'), _startUpload);
      return;
    }
    if (!mounted) return;
    final task = FileUploadTask(
      gateway: widget.gateway,
      sessionId: _sid,
      name: fileName,
      bytes: bytes,
    );
    _ul = task;
    _begin(_Mode.upload);
    try {
      final completed = await task.run(
        onProgress: (progress) {
          if (mounted) {
            setState(() {
              _frac = progress.fraction;
              _sent = progress.sent;
              _total = progress.total;
              _ci = progress.chunkIndex;
              _cn = progress.chunkCount;
            });
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _frac = 1;
        _mode = _Mode.menu;
        _notice = L10n.tr('ui-misc.s99', {
          'name': completed.file.name,
          'size': formatFileBytes(completed.file.bytes),
        });
      });
      widget.onChanged?.call();
    } on Object catch (error) {
      _handle(error, _startUpload);
    } finally {
      _ul = null;
    }
  }

  void _begin([_Mode mode = _Mode.menu]) => setState(() {
    _mode = mode;
    _busy = true;
    _cancelling = false;
    _frac = 0;
    _sent = 0;
    _total = 0;
    _ci = 0;
    _cn = 0;
    _notice = null;
    _error = null;
    _retry = null;
  });

  void _setError(String message, [VoidCallback? retry]) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _mode = _Mode.menu;
      _error = message;
      _notice = null;
      _retry = retry;
    });
  }

  void _handle(Object error, VoidCallback retry) {
    if (!mounted) return;
    if (fileOpWasCancelled(error)) {
      setState(() {
        _busy = false;
        _cancelling = false;
        _mode = _Mode.menu;
        _notice = L10n.tr('ui-misc.s100');
        _error = null;
        _retry = null;
      });
      return;
    }
    _setError(fileOpErrorMessage(error), retry);
  }

  Future<void> _cancelTransfer() async {
    if (_cancelling) return;
    setState(() => _cancelling = true);
    await (_dl?.cancel() ?? Future<void>.value());
    await (_ul?.cancel() ?? Future<void>.value());
  }
}

/// 重命名对话框：控制器由对话框自己持有。
///
/// 2026-12-03 修：原来在 `_askName` 的 finally 里 dispose，`showDialog` 一返回就
/// 释放，退场动画还在用同一个 TextEditingController，真机上抛
/// "A TextEditingController was used after being disposed"。
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.colors, required this.initial});

  final DsColors colors;
  final String initial;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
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
    backgroundColor: widget.colors.bgLayer1,
    title: Text(L10n.tr('ui-misc.s72')),
    content: TextField(
      controller: _controller,
      autofocus: true,
      decoration: InputDecoration(labelText: L10n.tr('ui-misc.s101')),
      onSubmitted: (value) => Navigator.pop(context, value),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(L10n.tr('ui-misc.s83')),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, _controller.text),
        child: Text(L10n.tr('ui-misc.s102')),
      ),
    ],
  );
}
