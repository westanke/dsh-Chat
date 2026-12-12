/// 斜杠命令与「重新生成 / 重试」（从 chat_state.dart 拆出，宪法 §7 单文件
/// ≤500 行）：只读写 ChatState 的 public 成员，UI 调用点仍走 chat_state 的
/// 同名薄转发。
library;

import '../design/l10n.dart';
import '../bridge/gateway.dart'; // RequestException
import '../bridge/models.dart'; // ChatMessage
import 'chat_state.dart';

/// 执行斜杠命令：`/xxx args` 整行走 command-execute 帧，不进用户气泡。
/// 回执以本地「命令卡」（role=='command'，seq=-1）注入会话流（m03878）；
/// 重拉历史后由 chat_history_actions 的 merge 逻辑保留。
Future<void> runChatCommand(ChatState state, String line) async {
  state.lastError = null;
  // 先上屏命令卡（用户立刻看到「收到了这条命令」），再去建会话/执行——
  // 新对话里建会话有一次网络往返，等回来再出卡就成了「点了没反应」（IKX5MV）。
  final card = ChatMessage(
    role: 'command',
    text: line,
    startedAt: DateTime.now().millisecondsSinceEpoch,
  );
  state.messages = [...state.messages, card];
  state.notifyUi();
  // 新对话没有 sessionId：先 session-create 再派发，别把 `/xxx` 当正文发。
  final id = await state.ensureSessionOpen();
  if (id == null) {
    final text = state.lastError ?? L10n.tr('chatui.s57');
    card.text = L10n.tr('chatui.s111', {'line': line, 'text': text});
    state.lastError = text;
    state.notifyUi();
    return;
  }
  // 归属到执行它的会话：reloadHistory 只拼回本会话的卡片，切会话不带过去
  // （真机 2026-11-23：命令结果挂在所有会话尾巴上，重进才消）。
  state.commandCards.putIfAbsent(id, () => <ChatMessage>[]).add(card);
  try {
    final r = await state.gateway.executeCommand(sessionId: id, line: line);
    final result = r['result'];
    final kind = result is Map ? (result['kind'] ?? '') as String : '';
    if (kind == 'error') {
      final text = result is Map && result['text'] is String
          ? result['text'] as String
          : L10n.tr('chatui.s62');
      card.text = '$line\n✗ $text';
      state.lastError = text;
      state.notifyUi();
      return;
    }
    final detail = result is Map && result['text'] is String
        ? (result['text'] as String).trim()
        : '';
    card.text = detail.isEmpty
        ? L10n.tr('chatui.s112', {'line': line})
        : '$line\n✓ $detail';
    // 成功的命令大多自带落盘事件（如 /model 走 session 事件）；保险起见
    // 重拉一次历史，把命令效果落到 UI。
    await state.reloadHistory();
    state.notifyUi();
  } on RequestException catch (e) {
    card.text = '$line\n✗ ${e.message}';
    state.lastError = L10n.tr('chatui.s113', {'error': e.message});
    state.notifyUi();
  }
}

/// 「重新生成」：重发指定助手消息之前（含）最后一条有正文的用户消息。
/// 协议没有 regenerate 帧，采用「重新提问」语义（对照 companion ChatRetry.kt：
/// 排除只有图片 / 空正文的用户消息）。
Future<void> regenerateChatAt(ChatState state, int index) async {
  if (state.streaming) return;
  final last = lastUserTextBefore(state.messages, index);
  if (last == null) return;
  await state.send(last);
}

/// 失败重试：重发历史里最后一条有正文的用户消息。
Future<void> retryChatLast(ChatState state) =>
    regenerateChatAt(state, state.messages.length - 1);
