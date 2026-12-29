// 会话列表的行模型。
//
// 列表只认行，不认消息：消息序列在不同折叠档位下派生出不同的行序列。
// 每行有一个稳定主键（key）——列表 diff、视口锚定、行级缓存都靠它。
//
// 结构参照 dsh-go（app/lib/ui/chat/chat_rows.dart），只借结构：
// 视觉、措辞、组件仍用本仓的 token 与既有 widget。

import 'package:flutter/foundation.dart';

import 'package:dshchat/bridge/dlog.dart';
import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/design/app_settings.dart';
import 'package:dshchat/ui/chat_expand_state.dart';
import 'package:dshchat/ui/turn_changes.dart';
import 'package:dshchat/ui/work_steps.dart';

/// 会话列表的一行。由 [deriveRows] 从消息序列派生。
sealed class ChatRow {
  const ChatRow();

  /// 稳定主键：同一批消息在多次派生之间保持不变。
  String get key;

  /// 用作视口分界锚点的候选：内容不会再被合并 / 替换的行。
  bool get stable => false;

  /// 这行对应的消息在消息列表里的下标；不属于任何消息的行取 -1。
  int get index => -1;

  /// 这一行的外观能否缓存。
  ///
  /// 内容不来自行自身的行不能缓存：流式正文每次重建都不同，
  /// 缓存下来会把最新一段文字冻住。
  bool get cacheable => true;
}

/// 用户消息。
final class UserRow extends ChatRow {
  const UserRow(this.message, {required this.index});

  final ChatMessage message;
  @override
  final int index;

  @override
  String get key => message.seq >= 0
      ? 'u${message.seq}'
      : 'pu${identityHashCode(message)}';

  @override
  bool get stable => message.seq >= 0;
}

/// 助手正文。
final class AssistantRow extends ChatRow {
  const AssistantRow(this.message, {required this.index});

  final ChatMessage message;
  @override
  final int index;

  @override
  String get key => message.seq >= 0
      ? 'a${message.seq}'
      : 'pa${identityHashCode(message)}';

  @override
  bool get stable => message.seq >= 0;
}

/// 工具过程组（一组工具调用）。
final class ProcessRow extends ChatRow {
  const ProcessRow(this.message, {required this.index});

  final ChatMessage message;
  @override
  final int index;

  @override
  String get key => 'g${processGroupKeyOf(message)}';
}

/// 失败提示行（内核在轮出错时给的那条）。
final class ErrorRow extends ChatRow {
  const ErrorRow(this.message, {required this.index});

  final ChatMessage message;
  @override
  final int index;

  @override
  String get key => 'e${message.seq}';
}

/// 模型重试行（内核 `llm/retry`）：可展开的「已重试模型请求（1/5）· 1s」。
final class RetryRow extends ChatRow {
  const RetryRow(this.message, {required this.index});

  final ChatMessage message;
  @override
  final int index;

  @override
  String get key => 'rt${message.retryInfo?.retryId ?? message.seq}';
}

/// 注入上下文块（`user/message` 且 `source.kind != 'user'`，如 runtime-context /
/// skill-catalog / time-context）：默认折叠成一行，点开看正文。
final class ContextRow extends ChatRow {
  const ContextRow(this.message, {required this.index});

  final ChatMessage message;
  @override
  final int index;

  @override
  String get key => message.seq >= 0
      ? 'ctx${message.seq}'
      : 'pctx${identityHashCode(message)}';

  @override
  bool get stable => message.seq >= 0;
}

/// 交付文件卡。
final class FilesRow extends ChatRow {
  const FilesRow(this.message, {required this.index});

  final ChatMessage message;
  @override
  final int index;

  @override
  String get key => 'fl${message.seq}';
}

/// 本机命令卡。
final class CommandRow extends ChatRow {
  const CommandRow(this.message, {required this.index});

  final ChatMessage message;
  @override
  final int index;

  @override
  String get key => 'c${message.seq}';

  /// 命令卡的正文会在原消息对象上就地改写（执行结果回填），
  /// 缓存下来会把旧结果冻住。
  @override
  bool get cacheable => false;
}

/// 轮尾行：这一轮结束的摘要（用时 / 失败），点按可收起轮内过程组。
final class TurnEndRow extends ChatRow {
  const TurnEndRow(this.turn, {required this.hasProcess});

  final TurnRange turn;

  /// 这一轮里有没有过程组（没有就不出轮尾行）。
  final bool hasProcess;

  @override
  String get key => 'te${turn.start}';

  @override
  bool get stable => true;
}

/// 本轮改动卡：轮尾之后，「改动了 N 个文件」+ 逐文件增删行数。
final class ChangeCardRow extends ChatRow {
  const ChangeCardRow(this.changes, {required this.anchorSeq});

  final TurnChanges changes;

  /// 该轮首条消息的 seq（行的稳定主键）。
  final int anchorSeq;

  @override
  String get key => 'ch$anchorSeq';

  @override
  bool get stable => true;
}

/// 本轮生成文件卡：本轮新建 / 最终回复里引用的图片与文件。
final class ArtifactCardRow extends ChatRow {
  const ArtifactCardRow(this.files, {required this.anchorSeq});

  final List<ArtifactFile> files;
  final int anchorSeq;

  @override
  String get key => 'ar$anchorSeq';

  @override
  bool get stable => true;
}

/// 「加载更早消息」入口。
final class HistoryMoreRow extends ChatRow {
  const HistoryMoreRow();

  @override
  String get key => 'hm';
}

/// 「更早的历史被服务端裁剪掉」提示。
final class HistoryTruncatedRow extends ChatRow {
  const HistoryTruncatedRow();

  @override
  String get key => 'ht';
}

/// 流式工具组（工具帧实时缓冲合成，尚未落盘）。
final class StreamingProcessRow extends ChatRow {
  const StreamingProcessRow(this.group);

  final ChatMessage group;

  @override
  String get key => 'sg${processGroupKeyOf(group)}';

  @override
  bool get cacheable => false;
}

/// 流式思考：**排在流式工具组前面**（2026-12-10 用户口径：思考过程中调用的
/// 命令要显示在思考下面，不能盖在思考上面）。思考结束（正文开始）后这一行
/// 收成一行摘要，命令组仍在它下面，页面高度自然回落。
final class StreamingThinkingRow extends ChatRow {
  const StreamingThinkingRow();

  @override
  String get key => 'sth';

  @override
  bool get cacheable => false;
}

/// 流式正文。
final class StreamingTextRow extends ChatRow {
  const StreamingTextRow();

  @override
  String get key => 'st';

  @override
  bool get cacheable => false;
}

/// 「回答被截断」提示。
final class MaxTokensRow extends ChatRow {
  const MaxTokensRow();

  @override
  String get key => 'mt';
}

/// 链路错误提示。
final class LinkErrorRow extends ChatRow {
  const LinkErrorRow(this.message, {this.onRetry});

  final String message;

  /// 可重试错误（bridge error.retryable）才给「重试」。
  final VoidCallback? onRetry;

  @override
  String get key => 'le${message.hashCode}${onRetry != null ? 'r' : ''}';
}

/// 派生行序列所需的输入。
class ChatRowsInput {
  const ChatRowsInput({
    required this.messages,
    required this.folded,
    required this.streaming,
    required this.hasMoreHistory,
    required this.historyTruncated,
    required this.streamingProcess,
    required this.streamReasoning,
    required this.maxTokensNotice,
    required this.linkError,
    this.errorRetry,
  });

  final List<ChatMessage> messages;
  final FoldedReplies folded;
  final bool streaming;
  final bool hasMoreHistory;
  final bool historyTruncated;
  final ChatMessage? streamingProcess;
  /// 本轮还在输出的思考文本（空 = 没有思考，不出思考行）。
  final String streamReasoning;
  final bool maxTokensNotice;
  final String? linkError;

  /// 错误条上的「重试」动作（仅 lastErrorRetryable 时传）。
  final VoidCallback? errorRetry;

  /// 派生结果的输入指纹：变了才重算。
  Object get signature => (
    messages.length,
    messages.isEmpty ? 0 : messages.last.seq,
    messages.isEmpty ? 0 : identityHashCode(messages.last),
    folded,
    streaming,
    hasMoreHistory,
    historyTruncated,
    streamingProcess == null ? 0 : identityHashCode(streamingProcess),
    streamReasoning,
    maxTokensNotice,
    linkError,
    errorRetry != null,
  );
}

/// 把消息序列折成列表行。
///
/// 规则：
/// - 「收起后显示的回复」= [FoldedReplies.finalOnly] 且轮已完成时，
///   轮里只留最终回答（流式中永不过滤）；
/// - 工具过程组、用户消息、文件卡、命令卡、失败提示恒可见；
/// - 每轮最后补一条 [TurnEndRow]（轮内没有过程组时不出）。
List<ChatRow> deriveRows(ChatRowsInput input) {
  final messages = input.messages;
  final visible = Set<ChatMessage>.identity()
    ..addAll(visibleMessagesOf(messages, input.folded, input.streaming));
  final turns = turnsOf(messages);
  final rows = <ChatRow>[];

  if (input.hasMoreHistory) rows.add(const HistoryMoreRow());
  if (input.historyTruncated) rows.add(const HistoryTruncatedRow());

  for (var i = 0; i < messages.length; i++) {
    final message = messages[i];
    if (!visible.contains(message)) continue;
    rows.add(_rowFor(message, i));
    final turn = _turnEndingAt(turns, i);
    if (turn == null) continue;
    if (!_turnHasProcess(messages, turn)) continue;
    // 轮还在跑：不出轮尾行（问题 4：没执行完不能显示「已完成」）；
    // 改动/生成卡同样等轮结束，工具结果没到齐时计数会一路跳。
    if (turnIsRunning(messages, turn, input.streaming)) continue;
    rows.add(TurnEndRow(turn, hasProcess: true));
    final changes = turnChangesOf(messages, turn);
    if (changes != null && !changes.isEmpty) {
      rows.add(ChangeCardRow(changes, anchorSeq: changes.anchorSeq));
    }
    final artifacts = turnArtifactsOf(messages, turn);
    if (artifacts.isNotEmpty) {
      rows.add(
        ArtifactCardRow(
          artifacts,
          anchorSeq: changes?.anchorSeq ?? messages[turn.start].seq,
        ),
      );
    }
  }

  // 顺序：思考 → 工具组 → 正文。思考在上面（它在描述「为什么调用」），
  // 命令跟在下面；思考结束自动收成一行，页面随之回缩。
  if (input.streaming && input.streamReasoning.trim().isNotEmpty) {
    rows.add(const StreamingThinkingRow());
  }
  final streamingGroup = input.streamingProcess;
  if (streamingGroup != null) rows.add(StreamingProcessRow(streamingGroup));
  if (input.streaming) rows.add(const StreamingTextRow());
  if (input.maxTokensNotice) rows.add(const MaxTokensRow());
  final error = input.linkError;
  if (error != null) rows.add(LinkErrorRow(error, onRetry: input.errorRetry));

  return _dedupe(_liftTurnEnd(rows));
}

/// 轮尾摘要行（`已完成 · N 次工具调用 · M 条消息`）挪到**这一轮工具组的上方**。
///
/// 2026-12-13 用户口径：「已完成这行挪到工具组上面才合理」。原来它排在整轮最后一条
/// 消息之后 —— 回复一长，摘要就被挤到屏幕外，既看不出这一轮干了多少活，也和它概括的
/// 那堆工具组隔了半屏。挪到该轮**第一个过程组之前**当抬头用；
/// 改动卡 / 生成卡仍留在轮尾（它们描述结果，不是过程）。
List<ChatRow> _liftTurnEnd(List<ChatRow> rows) {
  final out = List<ChatRow>.of(rows);
  for (var i = 0; i < out.length; i++) {
    final row = out[i];
    if (row is! TurnEndRow) continue;
    final turn = row.turn;
    var target = -1;
    for (var j = 0; j < i; j++) {
      final candidate = out[j];
      if (candidate is! ProcessRow) continue;
      if (candidate.index < turn.start || candidate.index >= turn.end) continue;
      target = j;
      break;
    }
    if (target < 0) continue; // 没有过程组（理论上不会走到，出这行前已判过）
    out.removeAt(i);
    out.insert(target, row);
  }
  return out;
}

/// 行 key 必须唯一。
///
/// 列表侧把 `rows[i].key` 当成行标识喂给 `_rowKeys`（行级 GlobalKey，目录跳转
/// 量位置用），`_index` 也是拿它建表。两行撞同一个 key 的后果不是「跳错位置」
/// 这种小事，而是**同一个 GlobalKey 同时挂在两个位置**——框架报
/// 「Duplicate GlobalKey detected in widget tree」，随后元素树的停用登记被打乱，
/// 之后每一帧都撞 `_InactiveElements.remove` / `_activateRecursively` 断言，
/// release 下表现成「某块内容永远画不出来、要重启 App」。
///
/// 真机现场（2026-12-12 21:33，鸿蒙）：`ar1499` 与 `sth` 两种 key 各撞过，
/// 灰块就是这条链路的下游。撞 key 的典型来源是**同一轮的消息在过渡期出现两份**
/// （本地回声 + 历史快照，或消息表被重复并回），于是 `turnsOf` 切出两个 start
/// 相同（或 anchorSeq 相同）的轮。这里以「先到先得」收口：保住列表本身可渲染，
/// 撞了就记一条日志，别让整页跟着躺。
List<ChatRow> _dedupe(List<ChatRow> rows) {
  final seen = <String>{};
  final out = <ChatRow>[];
  for (final row in rows) {
    if (!seen.add(row.key)) {
      DshLog.w('rows: 丢弃重复行 key=${row.key} (${row.runtimeType})');
      continue;
    }
    out.add(row);
  }
  return out.length == rows.length ? rows : out;
}

/// 一条消息对应哪一行。
ChatRow _rowFor(ChatMessage message, int index) {
  if (message.isUser) return UserRow(message, index: index);
  if (message.isProcess) return ProcessRow(message, index: index);
  if (message.isError) return ErrorRow(message, index: index);
  if (message.isRetry) return RetryRow(message, index: index);
  if (message.isContext) return ContextRow(message, index: index);
  if (message.role == 'files') return FilesRow(message, index: index);
  if (message.role == 'command') return CommandRow(message, index: index);
  return AssistantRow(message, index: index);
}

/// 找以 [index] 结尾的轮。
TurnRange? _turnEndingAt(List<TurnRange> turns, int index) {
  for (final turn in turns) {
    if (turn.end - 1 == index) return turn;
  }
  return null;
}

/// 一轮里有没有过程组。
bool _turnHasProcess(List<ChatMessage> messages, TurnRange turn) {
  for (var i = turn.start + 1; i < turn.end; i++) {
    if (messages[i].isProcess) return true;
  }
  return false;
}

/// 这次派生是不是「前插了更早的历史」：消息变多，且最老的非负 seq 变小。
///
/// 前插时老行的 delegate 下标不变（不变量见 chat_list.dart 文件头），
/// 列表不需要校正锚点；但行缓存要整体清掉——缓存按行对象记，
/// 行数组头部多了一段后旧的按下标算出来的间距会错位。
bool didPrependHistory(List<ChatMessage> previous, List<ChatMessage> next) {
  if (previous.isEmpty || next.length <= previous.length) return false;
  return _oldestSeq(next) < _oldestSeq(previous);
}

int _oldestSeq(List<ChatMessage> messages) {
  var oldest = 1 << 30;
  for (final m in messages) {
    if (m.seq >= 0 && m.seq < oldest) oldest = m.seq;
  }
  return oldest;
}
