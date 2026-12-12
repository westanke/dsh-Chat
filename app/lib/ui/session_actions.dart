/// 会话长按操作（重命名 / 归档）：从 sessions_drawer.dart 拆出控行数。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/capabilities.dart';
import '../bridge/capability_gate.dart';
import '../bridge/gateway.dart';
import '../bridge/models.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'chat_state.dart';
import 'composer_drafts.dart';

/// 长按会话：置顶 / 重命名 / 分叉 / 归档。
/// 归档/改名/置顶失败只在当前页 SnackBar 说明，不改本地列表——真值以服务端应答为准，
/// 动作成功后 `loadSessions()` / `refreshPinnedSessions()` 重拉。
Future<void> openSessionMenu(
  BuildContext context,
  ChatState state,
  DshSession session,
  DsColors c,
) async {
  final pinned = state.isSessionPinned(session.id);
  final action = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: c.bgLayer1,
    builder: (sheet) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Text(
              session.displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DsTypography.small.copyWith(color: c.labelSecondary),
            ),
          ),
          ListTile(
            leading: Icon(
              pinned ? Icons.push_pin : Icons.push_pin_outlined,
              color: c.labelPrimary,
            ),
            title: Text(
              pinned ? L10n.tr('sessions.s1') : L10n.tr('sessions.s2'),
              style: DsTypography.base.copyWith(color: c.labelPrimary),
            ),
            subtitle: Text(
              pinned ? L10n.tr('sessions.s3') : L10n.tr('sessions.s4'),
              style: DsTypography.caption.copyWith(color: c.labelTertiary),
            ),
            onTap: () => Navigator.of(sheet).pop('pin'),
          ),
          if (CapabilityGate.enabled(
            state.gateway,
            DsCapabilities.sessionRename,
          ))
            ListTile(
              leading: Icon(Icons.edit_outlined, color: c.labelPrimary),
              title: Text(
                L10n.tr('sessions.s5'),
                style: DsTypography.base.copyWith(color: c.labelPrimary),
              ),
              onTap: () => Navigator.of(sheet).pop('rename'),
            ),
          if (CapabilityGate.enabled(state.gateway, DsCapabilities.sessionFork))
            ListTile(
              leading: Icon(Icons.call_split, color: c.labelPrimary),
              title: Text(
                L10n.tr('sessions.s6'),
                style: DsTypography.base.copyWith(color: c.labelPrimary),
              ),
              subtitle: Text(
                L10n.tr('sessions.s7'),
                style: DsTypography.caption.copyWith(color: c.labelTertiary),
              ),
              onTap: () => Navigator.of(sheet).pop('fork'),
            ),
          if (CapabilityGate.enabled(
            state.gateway,
            DsCapabilities.sessionArchive,
          ))
            ListTile(
              leading: Icon(Icons.archive_outlined, color: c.danger),
              title: Text(
                L10n.tr('sessions.s8'),
                style: DsTypography.base.copyWith(color: c.danger),
              ),
              subtitle: Text(
                L10n.tr('sessions.s9'),
                style: DsTypography.caption.copyWith(color: c.labelTertiary),
              ),
              onTap: () => Navigator.of(sheet).pop('archive'),
            ),
          const SizedBox(height: 12),
        ],
      ),
    ),
  );
  if (action == null || !context.mounted) return;

  if (action == 'pin') {
    try {
      await state.setSessionPinned(session.id, !pinned);
    } on RequestException catch (e) {
      if (context.mounted) {
        await _alert(
          context,
          L10n.tr('sessions.s10', {
            'action': L10n.tr(pinned ? 'sessions.s1' : 'sessions.s2'),
          }),
          e.message,
          c,
        );
      }
    }
    return;
  }

  if (action == 'rename') {
    final title = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initial: session.displayTitle),
    );
    if (title == null || !context.mounted) return;
    try {
      await state.gateway.renameSession(session.id, title);
      await state.loadSessions();
    } on RequestException catch (e) {
      if (context.mounted) {
        _toast(context, L10n.tr('sessions.s11', {'message': e.message}));
      }
    }
    return;
  }

  if (action == 'fork') {
    try {
      final forked = await state.gateway.forkSession(session.id);
      await state.loadSessions();
      final created = state.sessions.where((s) => s.id == forked).firstOrNull;
      if (created != null) {
        await state.openSession(created);
      } else if (context.mounted) {
        _toast(context, L10n.tr('sessions.s12'));
      }
    } on RequestException catch (e) {
      if (context.mounted) {
        _toast(context, L10n.tr('sessions.s13', {'message': e.message}));
      }
    }
    return;
  }

  final ok = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(L10n.tr('sessions.s14')),
      content: Text(
        session.displayTitle,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(false),
          child: Text(L10n.tr('sessions.s15')),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: c.danger,
            foregroundColor: c.onBrand,
          ),
          onPressed: () => Navigator.of(dialog).pop(true),
          child: Text(L10n.tr('sessions.s16')),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  try {
    await state.gateway.archiveSession(session.id);
    // 会话没了，它那份输入草稿也一并清掉（草稿只在内存里，留着只会占位）。
    composerDrafts.clearDraft(session.id);
    if (state.sessionId == session.id) await state.newChat();
    await state.loadSessions();
  } on RequestException catch (e) {
    if (context.mounted) {
      _toast(context, L10n.tr('sessions.s17', {'message': e.message}));
    }
  }
}

void _toast(BuildContext context, String text) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// 置顶失败用对话框，不用 SnackBar：抽屉是全屏覆盖层，SnackBar 会落在它下面，
/// 用户看到的是「点了没反应」（真机验过）。对话框在覆盖层之上，且能放完整原因。
Future<void> _alert(
  BuildContext context,
  String title,
  String text,
  DsColors c,
) {
  return showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      backgroundColor: c.bgLayer1,
      title: Text(
        title,
        style: DsTypography.h4.copyWith(color: c.labelPrimary),
      ),
      content: Text(
        text,
        style: DsTypography.small.copyWith(color: c.labelSecondary),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(),
          child: Text(
            L10n.tr('sessions.s18'),
            style: DsTypography.base.copyWith(color: c.brand),
          ),
        ),
      ],
    ),
  );
}

/// 修剪会话标题：去首尾空白；空 → null（不可保存）；超长按 80 字截断
/// （桌面端重命名上限同口径；ws-sessions 不校验长度，客户端自己收敛）。
String? normalizeSessionTitle(String raw) {
  final title = raw.trim();
  if (title.isEmpty) return null;
  return title.length <= 80 ? title : title.substring(0, 80);
}

/// 重命名对话框：预填原标题，空白不能保存。
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initial});

  final String initial;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  )..selection = TextSelection.collapsed(offset: widget.initial.length);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = normalizeSessionTitle(_controller.text);
    return AlertDialog(
      title: Text(L10n.tr('sessions.s19')),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 80,
        textInputAction: TextInputAction.done,
        onChanged: (_) => setState(() {}),
        onSubmitted: (v) {
          final t = normalizeSessionTitle(v);
          if (t != null) Navigator.of(context).pop(t);
        },
        decoration: InputDecoration(hintText: L10n.tr('sessions.s20')),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(L10n.tr('sessions.s15')),
        ),
        FilledButton(
          onPressed: title == null
              ? null
              : () => Navigator.of(context).pop(title),
          child: Text(L10n.tr('sessions.s21')),
        ),
      ],
    );
  }
}
