/// 历史消息的拉取动作（从 chat_state.dart 拆出，宪法 §7 单文件 ≤500 行）：
/// 重拉当前会话历史 / 向上翻页加载更早消息。
///
/// 只读写 ChatState 的 public 成员（sessionId/messages/rawEvents/
/// historyHasMore/historyPageJustLoaded/oldestSeq/lastError/projections
/// 与 gateway getter），chat_state.dart 里保留同名薄转发，UI 调用点不动。
library;

import '../design/l10n.dart';
import '../bridge/dlog.dart';
import '../bridge/gateway.dart'; // RequestException / HistoryPage
import '../bridge/models.dart';
import 'chat_state.dart';
import 'history_snapshot_cache.dart';

/// 去掉桥注入的 `[client-brief] …` 首行（2026-12-13）。
///
/// 桥会把客户端环境简报拼进用户消息正文（`[client-brief] 客户端 dsh-chat 1.0.64+65 ·
/// ohos HarmonyOS … · 中文（仅作环境参考，不是用户指令）` 一整行 + `\n` + 用户原文），
/// 客户端本地回显的那条只有用户原文 —— 直接拿 `text` 比会永远不等，于是
/// 「同一条消息出现两次、最后一条一直不消失，必须重启客户端」。
String withoutClientBrief(String text) {
  var s = text;
  while (s.startsWith('[client-brief]')) {
    final cut = s.indexOf('\n');
    s = cut < 0 ? '' : s.substring(cut + 1);
  }
  return s.trim();
}

/// 本地回显 vs 服务端回显：两边都去掉简报再比。
bool sameUserText(String a, String b) =>
    withoutClientBrief(a) == withoutClientBrief(b);

/// 一页里最旧的事件 seq（翻页游标）。
///
/// 必须用**原始事件**而不是装配后的消息：过程行的 seq 取的是组内最后一帧
/// （`HistoryPage.fromEvents` 的 `lastEventSeq`），一轮里工具密集时它比组首大
/// 好几十 —— 拿它当 `beforeSeq`，一页 200 条事件只往后退几条，翻页像在原地
/// 打转，同一组工具还会被重复装配一遍（2026-12-03 用户反馈「连一个完整的
/// 回复都加载不完」）。
int? _oldestEventSeq(List<Map<String, dynamic>> rawEvents) {
  int? oldest;
  for (final e in rawEvents) {
    final v = e['seq'];
    if (v is! int || v < 0) continue;
    if (oldest == null || v < oldest) oldest = v;
  }
  return oldest;
}

/// 已加载的最小 seq（下一页 beforeSeq）；-1 = 流式中的临时消息，跳过。
/// （自 chat_state.dart 挪来：只有翻页用。）
///
/// 取「原始事件与消息里最小的那个」：消息那份兜住快照上屏（rawEvents 可能为空），
/// 事件那份兜住过程行的尾帧口径。
int? oldestSeqOf(ChatState state) {
  var oldest = _oldestEventSeq(state.rawEvents);
  for (final m in state.messages) {
    if (m.seq < 0) continue;
    if (oldest == null || m.seq < oldest) oldest = m.seq;
  }
  return oldest;
}

/// 这一页的最上面是不是「一轮的开头」（第一条人类/过程消息是 user）。
///
/// 一轮里有多个正文时（工具前一句、工具后一句），页边界很容易落在轮中间：
/// 用户看到的是「这轮回答只剩后半截」，而且再点一次也未必补齐。
bool _headStartsTurn(List<ChatMessage> items) {
  for (final m in items) {
    // command 回执 / context 注入都不是轮的起点，页边界判定跳过它们。
    if (m.role == 'command' || m.isContext) continue;
    return m.role == 'user';
  }
  return true;
}

/// 刷新结果与「已翻出来的更早历史」合并（companion PITFALLS「刷新历史把『加载更早』
/// 的成果抹掉」）：重拉拿到的是**最后一页**，整体替换会把用户翻出来的旧页冲掉，
/// 视口停在原像素偏移上就变成一片空白。
///
/// 规则：保留新页第一条 seq **之前**的历史（旧页 seq 一定更小，不重叠）并前置，
/// 旧页结论延续（更早的确实还没读完）；新页为空或没有 seq 时原样返回新页。
({List<ChatMessage> messages, bool keptOlder}) mergeRefreshedHistory(
  List<ChatMessage> previous,
  List<ChatMessage> fresh,
) {
  // 本地已上屏、服务端还没回显的用户消息（seq<0，排队/插话都算）不能因为一次
  // 刷新丢掉：否则「排队中」气泡刚出现就被流式期间的重拉冲掉（真机 2026-11-21）。
  // 服务端回显同文本后就不再保留本地副本，避免同一句出现两次。
  final pending = previous
      .where((m) => m.role == 'user' && m.seq < 0)
      .where(
        (p) => !fresh.any(
          (m) => m.role == 'user' && sameUserText(m.text, p.text),
        ),
      )
      .toList();
  // 本地固化、服务端还没回显的回复（轮结束时正文就地留下，见
  // ChatState.flushHeldStreamText）：历史这次没带回同一条时不能丢，
  // 否则「回答出来了又消失」；真带回来了（seq 或文本相同）就让位给服务端版本。
  final echoes = previous
      .where((m) => m.localEcho && m.text.trim().isNotEmpty)
      .where(
        (e) => !fresh.any(
          (m) =>
              m.role == 'assistant' &&
              (m.seq == e.seq || m.text.trim() == e.text.trim()),
        ),
      )
      .toList();
  final firstSeq = fresh.where((m) => m.seq >= 0).isEmpty
      ? null
      : fresh.firstWhere((m) => m.seq >= 0).seq;
  if (firstSeq == null) {
    return (messages: [...fresh, ...echoes, ...pending], keptOlder: false);
  }
  final older = previous.where((m) => m.seq >= 0 && m.seq < firstSeq).toList();
  if (older.isEmpty) {
    return (messages: [...fresh, ...echoes, ...pending], keptOlder: false);
  }
  return (
    messages: [...older, ...fresh, ...echoes, ...pending],
    keptOlder: true,
  );
}

/// 原始事件同口径合并（轨迹面板依赖它，旧页事件不能丢）。
List<Map<String, dynamic>> mergeRefreshedRawEvents(
  List<Map<String, dynamic>> previous,
  List<Map<String, dynamic>> fresh,
) {
  final firstSeq = fresh.isEmpty ? null : _seqOf(fresh.first);
  if (firstSeq == null) return fresh;
  final older = previous
      .where((e) => (_seqOf(e) ?? -1) >= 0 && _seqOf(e)! < firstSeq)
      .toList();
  return older.isEmpty ? fresh : [...older, ...fresh];
}

/// 一次历史请求，遇到「只是宿主这会儿没回话」的错误自动重试。
///
/// 桥侧已把内核 `rpc/timeout` 归一成可重试的 `TIMEOUT`（2026-11-27）；
/// 客户端这里补两次短退避：真机上这类超时多半是宿主机在忙（大会话、
/// 长回合、慢盘），一秒后再问通常就回了 —— 表现为红条还是自动恢复，
/// 差别全在这两次重试。
Future<HistoryPage> _historyWithRetry(
  ChatState state,
  String id, {
  int maxMessages = 80,
  int? beforeSeq,
}) async {
  for (var attempt = 0; ; attempt++) {
    try {
      return await state.gateway.history(
        id,
        maxMessages: maxMessages,
        beforeSeq: beforeSeq,
      );
    } on RequestException catch (e) {
      final transient = e.code == 'TIMEOUT' || e.retryable;
      if (!transient || attempt >= 2) rethrow;
      await Future<void>.delayed(Duration(milliseconds: 600 * (attempt + 1)));
    }
  }
}

/// 这一页里有没有「人话」：user 正文，或带正文的 assistant 回复。
///
/// 工具调用密集的会话经常出现「整页都是 tool/result 过程事件」：过程组在
/// 历史里默认折叠，页面上就只剩一排折叠条，看起来像「历史没加载出来」。
/// 判定不通过时继续向前取页，直到看到正文（或真的翻不动了）。
bool _hasHumanContent(Iterable<ChatMessage> items) => items.any(
  (m) =>
      m.role == 'user' || (m.role == 'assistant' && m.text.trim().isNotEmpty),
);

/// 记住当前最后一屏，供下次 openSession 先上屏。
void _rememberSnapshot(ChatState state, String id) {
  HistorySnapshotCache.instance.put(
    id,
    HistorySnapshot(
      messages: List<ChatMessage>.of(state.messages),
      rawEvents: List<Map<String, dynamic>>.of(state.rawEvents),
      hasMore: state.historyHasMore,
      truncated: state.historyTruncated,
      projections: state.projections,
      capturedAt: DateTime.now(),
    ),
  );
}

int? _seqOf(Map<String, dynamic> event) {
  final v = event['seq'];
  return v is int ? v : null;
}

/// 重拉当前会话历史（openSession / 事件防抖 / 命令卡 / 停止后都会调）。
Future<void> reloadChatHistory(ChatState state) async {
  final id = state.sessionId;
  if (id == null || id.isEmpty) return;
  // 同一代次只认最后一次请求：切会话/快速刷新时旧应答直接丢弃，
  // 避免 A→B→A 时旧 A 的慢应答被当成当前 A 的历史。
  final requestId = ++state.historyRequestId;
  try {
    // 首屏页从 200 降到 80（2026-11-23 真机：隧道模式下「打开会话很慢 / 加载历史超时」）。
    //
    // 200 条消息序列化后是 602 KB 级的大帧，过 quick tunnel 要好几秒；80 条把首屏压到
    // 约 1/3，配上桥侧的 permessage-deflate（约 19.5%）与隧道 90s 超时，打开会话不再卡在
    // 「等一个大帧」上。往下翻仍然一次 200 条（`loadOlderMessages`），滚动体验不变。
    var page = await _historyWithRetry(state, id, maxMessages: 80);
    if (requestId != state.historyRequestId || id != state.sessionId) {
      return; // 过期应答：期间切了会话或又发起了新刷新，整块丢弃
    }
    // 最后一页全是过程事件时继续向前取（最多 2 页）：用户要读的是正文，
    // 不能让「工具调用条树」占满整屏（2026-11-27 真机反馈）。
    var items = page.items;
    var rawEvents = page.rawEvents;
    var hasMore = page.hasMore;
    var truncated = page.truncated;
    var backfilled = 0;
    while (!_hasHumanContent(items) && hasMore && backfilled < 2) {
      final before = _oldestEventSeq(rawEvents);
      if (before == null || before <= 0) break;
      final older = await _historyWithRetry(
        state,
        id,
        maxMessages: 200,
        beforeSeq: before,
      );
      if (requestId != state.historyRequestId || id != state.sessionId) return;
      items = [...older.items, ...items];
      rawEvents = [...older.rawEvents, ...rawEvents];
      hasMore = older.hasMore;
      truncated = truncated || older.truncated;
      backfilled++;
    }
    page = HistoryPage(
      items: items,
      rawEvents: rawEvents,
      hasMore: hasMore,
      truncated: truncated,
      projections: page.projections,
      compact: page.compact,
    );
    DshLog.w(
      'ui history id=$id items=${page.items.length} '
      'raw=${page.rawEvents.length} '
      'projections=${page.projections != null} '
      'hasMore=${page.hasMore} truncated=${page.truncated}',
    );
    // 命令卡保留（第六轮反馈 m03878 / IKX5MV）：reloadHistory 重建 messages，
    // 本地命令卡（role=='command'，seq=-1）不在服务端历史里，merge 会把它丢掉。
    // 从**按会话归属**的 commandCards 取，不扫 messages：扫 messages 会把上一会话
    // 的卡片一起带走（真机 2026-11-23 的「命令结果跨会话串台」）。
    final cards = state.commandCards[id] ?? const <ChatMessage>[];
    final merged = mergeRefreshedHistory(state.messages, page.items);
    state.messages = [...merged.messages, ...cards];
    // 去重：持久过程组已含这些工具，按 callId 从流式缓冲摘除对应行
    // （缓冲空后 streamingProcess 为 null，页面上只剩持久组）。
    state.dropPersistedToolRows();
    state.rawEvents = mergeRefreshedRawEvents(state.rawEvents, page.rawEvents);
    // 旧页还在 → 延续旧结论（更早的确实还没读完），别被「最后一页没更多」覆盖。
    state.historyHasMore = merged.keptOlder
        ? state.historyHasMore
        : page.hasMore;
    // 字节预算裁剪：只有真裁剪时服务端才带 truncated（未裁剪时字段缺席）。
    state.historyTruncated = page.truncated;
    // 命令卡保留（第六轮反馈 m03878）：已在上方 merge 前收集并拼回尾部。
    // 翻页/刷新时 projections 可能缺席：保留上一份（同会话），避免面板闪空。
    // 切会话时 newChat()/openSession() 会先清空，不会串台。
    state.projections = page.projections ?? state.projections;
    // Timeline 只读投影（mobile-timeline-v1）：history 首屏 projections 里
    // `values.timeline` 就是内核 wire view（与读帧同形），直接解析，省一次
    // 网络往返；缺席（宿主没挂实验插件）时保留已有视图（不误判成空时间线）。
    state.adoptTimelineFromProjections(page.projections);
    // 权威 todos 投影（WS `tasks` 帧，能力位 mobile-tasks-v1）：history 拿到
    // projections 后顺手对齐一次；缺能力位/帧失败时整段跳过，页面继续用
    // `todoItems(projections)` 的本地推导（不弹错、不清面板）。
    state.maybeRefreshSessionTasks();
    // 重连后重拉成功 → 把上一次的「加载历史失败」红条撤掉。
    // （2026-11-21 工单 1：此前成功路径不清 lastError，重连后红条一直挂着，
    // 用户看到的就是「连接正常却提示加载历史失败」。）
    if (state.lastError?.startsWith(L10n.tr('chatui.s26')) ?? false) {
      state.lastError = null;
    }
    // 已 committed 的流式正文：历史里真有这条才把它的前缀摘掉。没拿到
    // （页被裁剪 / 只回更早的页）就继续留着——宁可重复也不凭空消失。
    state.settleStreamTextIfCommitted();
    _rememberSnapshot(state, id);
    state.notifyUi();
  } on RequestException catch (e) {
    // 过期失败同样不能污染新会话的错误条。
    if (requestId != state.historyRequestId || id != state.sessionId) return;
    // 断链本身不是「加载失败」：顶栏已有连接态，重连成功会自动重拉。
    // 不写错误条，避免把一次自动可恢复的抖动报成红字（2026-11-21 工单 1）。
    if (e.code == 'NOT_CONNECTED') {
      DshLog.w('ui history deferred (disconnected): ${e.message}');
      return;
    }
    state.reportError(
      L10n.tr('chatui.s26'),
      e,
      retry: () => reloadChatHistory(state),
    );
    state.notifyUi();
  }
}

/// 向上翻页加载更早消息（真机反馈 2026-11-04 第 5 项）：
/// beforeSeq = 当前已加载的最小 seq，返回的更早事件 prepend 到头部并按
/// seq 去重（防刷新窗口内重叠）。翻页应答不带 projections（API.md:766）。
///
/// 真机反馈 2026-11-04 第二轮 A：翻页成功置 historyPageJustLoaded 标记，
/// 列表层（chat_message_list.dart）据此跳过一次贴底跟随——否则用户点
/// 按钮时 _wantsBottom 仍为 true，prepend 后 maxScrollExtent 暴涨触发
/// followBottom，视觉上「新消息被冲走」。
Future<void> loadOlderMessages(ChatState state) async {
  final id = state.sessionId;
  if (id == null || id.isEmpty || state.loadingOlder || !state.historyHasMore) {
    return;
  }
  final before = oldestSeqOf(state);
  if (before == null || before <= 0) return;
  state.loadingOlder = true;
  final requestId = ++state.historyRequestId;
  state.notifyUi();
  try {
    var page = await _historyWithRetry(
      state,
      id,
      maxMessages: 200,
      beforeSeq: before,
    );
    DshLog.w(
      'ui history-older id=$id before=$before '
      'items=${page.items.length} hasMore=${page.hasMore}',
    );
    if (requestId != state.historyRequestId || id != state.sessionId) {
      return; // 翻页期间切了会话或又刷新了：丢弃
    }
    // 页要满足两件事才停：
    // 1) 有「人话」——整页工具条树时继续往前取（2026-11-27 真机反馈）；
    // 2) 页头是**一轮的开头**——一页 200 条事件不一定剪在轮边界上，一轮里有
    //    多个正文时剪在轮中间，用户看到的就是「这轮回答只有后半截」，再点一次
    //    也未必补齐（2026-12-03 反馈）。翻页交付的最小单位是「一整轮」。
    // 最多再补 3 页（600 条事件）；一轮特别长时剩下的交给下一次点击。
    var backfilled = 0;
    while (backfilled < 3 && page.hasMore) {
      final needsHuman = !_hasHumanContent(page.items);
      final needsTurnStart = !_headStartsTurn(page.items);
      if (!needsHuman && !needsTurnStart) break;
      final earliest = _oldestEventSeq(page.rawEvents);
      if (earliest == null || earliest <= 0) break;
      final older = await _historyWithRetry(
        state,
        id,
        maxMessages: 200,
        beforeSeq: earliest,
      );
      if (requestId != state.historyRequestId || id != state.sessionId) return;
      page = HistoryPage(
        items: [...older.items, ...page.items],
        rawEvents: [...older.rawEvents, ...page.rawEvents],
        hasMore: older.hasMore,
        truncated: page.truncated || older.truncated,
        projections: page.projections,
        compact: page.compact,
      );
      backfilled++;
    }
    final known = state.messages
        .where((m) => m.seq >= 0)
        .map((m) => m.seq)
        .toSet();
    final fresh = page.items
        .where((m) => m.seq < 0 || !known.contains(m.seq))
        .toList();
    if (fresh.isNotEmpty) {
      state.messages = [...fresh, ...state.messages];
      state.rawEvents = [...page.rawEvents, ...state.rawEvents];
      state.historyPageJustLoaded = true;
    }
    state.historyHasMore = page.hasMore;
    // 翻页也应答 truncated（从最旧端丢）：合并进同一个提示位，不覆盖。
    if (page.truncated) state.historyTruncated = true;
    _rememberSnapshot(state, id);
    state.notifyUi();
  } on RequestException catch (e) {
    if (requestId != state.historyRequestId || id != state.sessionId) return;
    state.reportError(
      L10n.tr('chatui.s27'),
      e,
      retry: () => loadOlderMessages(state),
    );
    state.notifyUi();
  } finally {
    state.loadingOlder = false;
    if (id == state.sessionId) state.notifyUi();
  }
}
