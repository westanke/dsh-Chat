/// 会话状态容器：编排 GatewayClient 与 UI（官方聊天页行为对齐）。
/// 数据流：delta 累积流式 → committed 后重拉 history 保证顺序正确。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../design/l10n.dart';
import '../bridge/device.dart';
import '../bridge/capabilities.dart';
import '../bridge/dlog.dart';
import '../bridge/device_tools_binder.dart';
import '../bridge/gateway.dart';
import '../bridge/hosts.dart';
import '../bridge/image_transfer.dart';
import '../bridge/gateway_upload.dart';
import '../bridge/mobile_frames.dart';
import '../bridge/models.dart';
import '../bridge/queue.dart';
import '../bridge/session_read.dart';
import '../bridge/timeline.dart';
import '../design/app_settings.dart';
import 'hitl_state.dart';
import 'chat_command_actions.dart';
import 'chat_history_actions.dart';
import 'chat_queue_actions.dart';
import 'chat_expand_state.dart';
import 'chat_sticky_collapse.dart';
import 'chat_hitl_actions.dart';
import 'history_snapshot_cache.dart';
import 'chat_setup_state.dart';
import 'composer_drafts.dart';
import 'mobile_workspace.dart';
import 'quote_preview.dart';
import 'session_groups.dart';
import 'streaming_tools.dart';

export 'hitl_state.dart';

part 'chat_state_events.dart';
part 'chat_state_push.dart';
part 'chat_state_ws.dart';

/// 纯函数：取 [0..end] 区间里最后一条有正文的用户消息文本
/// （对照 companion ChatRetry.kt：排除只有图片 / 空正文的用户消息）。
/// 抽成顶层函数便于单测，协议没有 regenerate 帧，重新生成=重新提问。
String? lastUserTextBefore(List<ChatMessage> messages, int end) {
  if (messages.isEmpty) return null;
  String? last;
  final stop = end.clamp(0, messages.length - 1);
  for (var i = 0; i <= stop; i++) {
    final m = messages[i];
    if (m.role == 'user' && m.text.trim().isNotEmpty) last = m.text;
  }
  return last;
}

/// 批量归档的结果：桥只有单条归档，抽屉多选是逐条调用后汇总。
///
/// 部分失败不中止整批（先尽可能归档），把成功/失败数交给 UI 如实报告。
class BatchArchiveResult {
  const BatchArchiveResult({required this.archived, required this.failed});

  final int archived;
  final int failed;

  bool get ok => failed == 0;
  int get total => archived + failed;
}

class ChatState extends ChangeNotifier
    with GroupExpandState, ChatSetupState, StickyCollapseState {
  ChatState(this._gateway) {
    _sub = _gateway.events.listen(_handleGatewayEvent);
    _stateSub = _gateway.state.listen(_onGatewayState);
    // 会话已读记录（能力位 session-read-v1）：老桥不发帧，行为与之前一致。
    _readSub = _gateway.sessionReadFrames.listen(_onSessionReadFrame);
    // HITL 卡片要自己驱动重建：hitl 表变更（含 replay/REST 合流）直达 UI，
    // 不依赖 reloadHistory「碰巧」触发（2026-11-16 真机：replay 晚于 reloadHistory 时提问卡永不出现）。
    hitl.addListener(notifyUi);
    appSettings.addListener(notifyUi); // 通用设置变更直达会话页（列表读 appSettings）
    unawaited(_resolveHostLabel());
  }

  /// 当前主机的名字（抽屉底部的主标题）：多服务端之后「设备名」不够用了 ——
  /// 两台桥下设备名都是同一台手机，看不出现在连的是哪台。按当前 baseUrl 匹配本地记录，
  /// 匹配不到（用户手填地址没走过配对）就保持空，界面回落设备名。
  String hostLabel = '';

  Future<void> _resolveHostLabel() async {
    if (hostLabel.isNotEmpty) return; // 切换时 main 已经按记录给了名字，别覆盖
    final base = _gateway.baseUrl;
    try {
      final hosts = await DshHosts.load();
      DshHost? exact;
      for (final h in hosts) {
        if (h.baseUrl == base || h.candidates.contains(base)) {
          exact = h;
          break;
        }
      }
      // iroh 隧道每次启动换回环端口，本地记录里存的是旧端口 —— 回环地址且
      // 只有一台登记了回环候选时按它认（多台都走 iroh 就认不出来，回落设备名）。
      if (exact == null && Uri.parse(base).host == '127.0.0.1') {
        final loopbacks = hosts
            .where(
              (h) => h.candidates.any((c) => Uri.parse(c).host == '127.0.0.1'),
            )
            .toList();
        if (loopbacks.length == 1) exact = loopbacks.single;
      }
      final name = exact?.displayName.trim() ?? '';
      if (name.isNotEmpty && name != hostLabel) {
        hostLabel = name;
        notifyUi();
      }
    } on Object {
      // 本地记录读不到就保持设备名，不因存储异常拖垮抽屉。
    }
  }

  /// 手机能力（device-tools）接线器：`main.dart` 在网关就绪后挂上，随网关重建。
  /// null = 这台设备没有原生实现（桌面/iOS 未实现）或桥没开 device-tools-v1。
  DeviceToolsBinder? deviceTools;

  final GatewayClient _gateway;
  StreamSubscription<GatewayEvent>? _sub;
  StreamSubscription<GatewayState>? _stateSub;
  StreamSubscription<SessionReadFrame>? _readSub;

  GatewayState get connectionState => _gateway.currentState;

  /// 权限档位 chip 需要：底层网关（发 permission-options / permission 帧）。
  @override
  GatewayClient get gateway => _gateway;

  /// 当前会话权限档位 value（projections.values.permissions.currentValue；
  /// 投影缺席/没有该条时为 null，UI 显示「权限」并可拉 permission-options）。
  String? get currentPermission {
    final values = projections?['values'];
    if (values is! Map) return null;
    final p = values['permissions'];
    if (p is! Map) return null;
    final v = p['currentValue'];
    return v is String && v.isNotEmpty ? v : null;
  }

  /// HITL 挂起表（question_card.dart 渲染；事件转发见 chat_state_events.dart）。
  HitlState get hitlState => hitl;

  /// 唯一一条单题提问：输入条文字直接当答案（一个请求 + 一题；有审批不抢答）。
  PendingQuestion? get singleOpenQuestion {
    final list = hitl.sessionQuestions(sessionId);
    if (list.length != 1) return null;
    final request = list.single;
    if (request.questions.length != 1) return null;
    if (hitl.sessionApprovals(sessionId).isNotEmpty) return null;
    return request;
  }

  /// 当前设备名（抽屉底部账号栏显示，官方是手机号；bridge 侧是设备档案）。
  String get deviceLabel {
    final d = _gateway.device;
    final name = (d?['name'] as String?)?.trim() ?? '';
    if (name.isNotEmpty) return name;
    return 'DSH Bridge';
  }

  /// 当前连接地址（抽屉底部绿点旁显示，真机反馈第三轮 3）：
  /// baseUrl 去掉协议前缀，只留 host[:port]。
  String get connectionLabel {
    final raw = _gateway.baseUrl;
    final stripped = raw.replaceFirst(RegExp(r'^https?://'), '');
    return stripped.isEmpty ? raw : stripped;
  }

  /// 会话分组：实现在 session_groups.dart（顶层纯函数，宪法 500 行拆分）。
  /// 真机反馈 2026-11-16：时间优先分桶（今天/昨天/更早），超 2 天折叠。
  List<SessionGroup> get sessionGroups => groupSessionsByTime(sessions);

  @override
  String? sessionId;
  String? _pendingSessionId;

  /// 历史请求代次：切会话/新建会话时递增，旧会话的慢应答回来直接丢弃。
  /// 只靠 `id != sessionId` 不够：A→B→A 快速往返时，旧 A 应答会被误认成
  /// 当前 A 的历史，和正在执行的会话串台。
  int historyRequestId = 0;

  /// 首屏历史正在加载：切会话时先清空 messages 防串台，但空态不能直接
  /// 当成「新对话」——历史可能要几秒才回来，期间应显示加载态。
  bool loadingHistory = false;

  @override
  List<DshSession> sessions = [];

  /// 「显示已归档」开关打开后拉到的归档会话（bridge `sessions{archived:true}`
  /// 只列归档，不混在 [sessions] 里；恢复能力桥暂不提供，只能查看/打开）。
  List<DshSession> archivedSessions = const [];
  bool showArchived = false;
  bool loadingArchived = false;

  /// 置顶会话 id（内核 workspace 清单的顶层 `pinnedSessionIds`，顺序即
  /// 内核置顶顺序：最近置顶在前）。抽屉顶部「置顶」分组按此排序。
  Set<String> pinnedSessionIds = <String>{};

  /// 未读会话 id（**只存本页内存，不落盘**）。
  ///
  /// 判定：非当前会话收到回合正常结束/失败事件时标未读（打开会话即清）。
  /// 不做历史回放标记——否则一启动整屏都会是未读，正是要避免的假象。
  final Set<String> unreadSessionIds = <String>{};

  List<ChatMessage> messages = [];

  /// 命令卡（role=='command'，seq=-1）**按会话归属**保存：服务端历史里没有这类
  /// 本地回执，reloadHistory 重建 messages 时要拼回尾部。必须按会话 id 归属：
  /// 只存在 messages 里的话，切会话时 merge 会把上一会话的卡片当本地消息保留，
  /// 于是「A 执行的命令结果挂在所有会话尾巴上，重进才消」（真机 2026-11-23）。
  final Map<String, List<ChatMessage>> commandCards = {};

  /// 待发送队列（mobile-queue-v1；老桥恒空；身份用 inboxId）。
  List<QueueEntry> queue = const [];

  bool get queueSupported => _gateway.hasCapability(queueCapability);

  /// 翻译器：**只在真的能翻时**返回非 null，否则 null。
  ///
  /// 调用方拿它当「出不出『译』按钮」的唯一判据 —— 把能力判定收在一处，
  /// 免得每个渲染点各自 `hasCapability(...)` 一遍、各判各的。
  ///
  /// 为什么要听 [CotTranslator.supported] 而不是只读能力位：能力位在 hello 里到、
  /// 端点目录在**之后**一帧才到，两者之间 `supported` 为假 —— 那正是「点了才报
  /// endpoint-unknown」的窗口，必须等目录到了再出按钮。
  CotTranslator? get translatorIfSupported {
    final t = _gateway.translator;
    return t.supported ? t : null;
  }

  /// 新建会话的待定工作目录（2026-11-15 反馈）：null = 默认「手机会话」
  /// 工作区；非空时 send() 首条消息走 session-create{rootId,cwd}，
  /// 会话建好即清；newChat() 也清（不沿用上次选择）。
  SessionLocation? pendingLocation;

  /// 目录 sheet 的写入入口（含通知；别直接赋值）。
  void setPendingLocation(SessionLocation? loc) {
    pendingLocation = loc;
    notifyListeners();
  }

  /// 引用追问：输入条上方挂着的引用；发送时由装配层拼进正文。
  QuoteTarget? quote;

  /// 挂一条引用（消息操作条回调）。
  void quoteFrom(QuoteTarget target) {
    quote = target;
    notifyListeners();
  }

  /// 取消引用。
  void clearQuote() {
    if (quote == null) return;
    quote = null;
    notifyListeners();
  }

  /// 「跳到引用原消息」的请求：点引用横幅时 +1，列表据此滚到该行。
  ///
  /// 用序号 + 方向而不是消息对象：目标行可能还没加载（往上翻历史），
  /// 列表按 (seq, fromUser) 推出主键、必要时先翻页。
  ({int seq, bool fromUser})? revealTarget;
  int revealEpoch = 0;

  /// 请求把视图滚到 [seq] 那条消息（[fromUser] 区分同序号的两条）。
  void revealMessage({required int seq, required bool fromUser}) {
    if (seq < 0) return; // 流式占位没有稳定序号
    revealTarget = (seq: seq, fromUser: fromUser);
    revealEpoch += 1;
    notifyListeners();
  }

  /// 顶层动作文件的对外通知入口（notifyListeners 是 protected）。
  void notifyUi() {
    // 粘性条全局开关关掉时立刻清掉跟踪/可见态：
    // 否则用户在设置里关了开关，当前会话已挂着的顶栏不会消失。
    if (!appSettings.stickyCollapseEnabled) clearStickyCollapse();
    notifyListeners();
  }

  /// 历史翻页（真机反馈 2026-11-04 第 5 项）：
  /// [historyHasMore] 服务端还有更早事件（history 应答 hasMore）；
  /// [loadingOlder] 翻页请求进行中（按钮转圈/防重复点击）。
  String? _mobileWorkspaceId; // 本连接内已知的手机工作区（mobile_workspace.dart）

  bool historyHasMore = false;
  bool loadingOlder = false;

  /// 服务端按字节预算裁掉了最旧端事件（history 应答 `truncated`，
  /// bridge history-byte-budget-v1）。列表头显示一次「部分历史未显示」。
  bool historyTruncated = false;

  /// 翻页刚 prepend 过更早消息（第二轮反馈 A）：列表层消费后清零，
  /// 用于跳过一次贴底跟随，保住用户阅读位置。
  bool historyPageJustLoaded = false;

  /// 已加载的最小 seq（下一页 beforeSeq）；-1 = 流式中的临时消息，跳过。
  /// 当前会话的原始历史事件（轨迹 Sheet 本地分组用，零网络请求）。
  /// 形状：[{type, seq, time, data}]，data 为原样 Map。
  List<Map<String, dynamic>> rawEvents = [];

  /// 服务端算好的投影（团队 / TODO / 权限等）。可能为 null：内核没给基线时
  /// 整个字段缺席，且只在 history 首屏带、翻页不带（API.md:165,766）。
  /// 面板必须容忍缺席，不能把「读不到」渲染成「功能不存在」。
  Map<String, dynamic>? projections;

  /// 当前会话的**权威** todos 投影（WS `tasks` 帧，能力位 `mobile-tasks-v1`）。
  /// null = 没拉到 / 老桥不支持 → 页面继续用 `todoItems(projections)` 的本地推导。
  /// 拉取成功时已合并进 [projections]（见 `projectionsWithTodos`），
  /// 因此现有页面（chat_page / todo_dock 读 projections）无需改动即可看到权威值。
  SessionTasks? sessionTasks;

  /// 目标激活态（`goal-updated.activation`，bridge `ws-pushes.ts:280-320`）。
  /// 只对「目标是否曾被用户确认激活」有用；空串 = 桥没给。
  String goalActivation = '';

  /// 轮大纲（`turn-outline-updated` 整份推送，对照表 §1）。
  /// 直接替换不做合并：桥推的是全量数组；UI 侧按 turn 号索引渲染。
  List<TurnOutlineEntry> turnOutline = const [];

  /// 已应用的 `turn-outline-updated.asOfSeq`（跨连接不保证单调，靠它丢弃乱序旧版）。
  int? turnOutlineAsOfSeq;

  /// Timeline 只读投影（WS `timeline` 读帧 / `timeline-updated` 推送帧，
  /// 能力位 [DsCapabilities.mobileTimeline]）。解析后的 wire view；
  /// null = 宿主没挂实验插件 / 老桥不支持 / 结构不可用（fail-closed）。
  /// 桥缺席时不推帧，所以 null 不代表「空时间线」——UI 入口据此隐藏。
  TimelineView? timeline;

  /// 已应用的 `timeline-updated.asOfSeq`（跨连接不保证单调，丢弃乱序旧版）。
  int? timelineAsOfSeq;

  /// 最近一次收到 `subscribed` 确认的会话 id（空串 = 还没确认过）。
  String lastSubscribedSessionId = '';

  /// 每个会话的最近一次 `chat.session.snapshot`（cursor 切点）。
  final Map<String, SessionSnapshot> sessionSnapshots = {};

  /// 每个会话**第一次**见到的快照（resync 比较的基线）。
  final Map<String, SessionSnapshot> sessionSnapshotBaselines = {};

  /// 最近一次紧凑历史预取（`compact:true`；能力位 `history-compact-v1`）。
  /// 只作缓存，不参与首屏渲染——首屏默认行为保持非紧凑。
  HistoryPage? compactHistoryPrefetch;

  /// tasks 帧按会话节流（history 重拉在流式期间很密集，避免每帧都打一次 tasks）。
  final Map<String, DateTime> _tasksRefreshedAt = {};

  // ---- HITL 问答 / 审批（真机反馈补充：DSH 向用户提问）----
  // 状态与动作在 hitl_state.dart（宪法 §7 拆分）；这里组合并转发事件。

  final HitlState hitl = HitlState();

  List<PendingQuestion> get sessionQuestions =>
      hitl.sessionQuestions(sessionId);

  List<PendingApproval> get sessionApprovals =>
      hitl.sessionApprovals(sessionId);

  /// 当前会话标题（顶栏居中显示，官方行为：会话名 + 新对话无标题）。
  String get sessionTitle {
    final id = sessionId;
    if (id == null || id.isEmpty) return '';
    for (final s in sessions) {
      if (s.id == id) return s.displayTitle;
    }
    return '';
  }

  /// 流式缓冲（text / reasoning 分开累积）。
  String streamText = '';
  String streamReasoning = '';
  bool streaming = false;

  /// 本端「点了发送」的累计次数，只增不减。
  ///
  /// 列表用它判断「这条用户消息是用户自己刚发的」：用户可能正往上翻历史
  /// （`_wantsBottom` 已被拖拽置 false），此时发消息他一定是想看自己这条和
  /// 接下来的回答，列表要把贴底意图重新点起来并滚过去（2026-12-04 真机反馈
  /// 「发送后不会自动拉到正文最底部，还停在原来的地方」）。
  int sendEpoch = 0;

  /// 错误条文案。用 setter 而不是裸字段：任何直接赋值（包括置 null）都要
  /// 清掉上一次的「重试」动作，避免错误内容换了、按钮还挂着旧回调。
  String? _lastError;
  @override
  String? get lastError => _lastError;
  @override
  set lastError(String? value) {
    _lastError = value;
    lastErrorRetryable = false;
    lastErrorRetry = null;
    lastErrorRetryAfterMs = null;
  }

  /// 最近一次错误是否可重试（bridge error.retryable 透传）。
  bool lastErrorRetryable = false;

  /// 错误条上的「重试」动作；仅 [lastErrorRetryable] 为 true 时非空。
  VoidCallback? lastErrorRetry;

  /// 429 的 details.retryAfterMs（UI 提示「约 N 秒后再试」）。
  int? lastErrorRetryAfterMs;

  /// 统一错误上报：把 RequestException 的 retryable/details/statusCode 带到
  /// UI，并决定给不给「重试」。429 只给等待提示（立即重试只会再撞限流）。
  void reportError(String prefix, RequestException e, {VoidCallback? retry}) {
    if (e.rateLimited) {
      final seconds = e.retryAfterSeconds;
      _lastError = seconds == null
          ? L10n.tr('chatui.s46', {'prefix': prefix, 'error': e.message})
          : L10n.tr('chatui.s47', {
              'prefix': prefix,
              'error': e.message,
              'seconds': seconds,
            });
      lastErrorRetryable = false;
      lastErrorRetry = null;
      lastErrorRetryAfterMs = e.retryAfterMs;
      return;
    }
    _lastError = '$prefix：${e.message}';
    lastErrorRetryable = e.retryable;
    lastErrorRetry = e.retryable ? retry : null;
    lastErrorRetryAfterMs = e.retryAfterMs;
  }

  bool get isEmpty => !streaming && !loadingHistory && messages.isEmpty;

  // ---- 对外动作 ----

  Future<void> loadSessions() async {
    try {
      sessions = await _retryTransient(() => _gateway.sessions());
      // 归档区只控制「看不看得见」：开关开着就跟着刷新，别让归档动作后的
      // 旧条目一直留在抽屉里。
      if (showArchived) {
        try {
          archivedSessions = await _retryTransient(
            () => _gateway.sessions(archived: true),
          );
        } on RequestException catch (e) {
          reportError(
            L10n.tr('chatui.s48'),
            e,
            retry: () => loadArchivedSessions(),
          );
        }
      }
      notifyListeners();
    } on RequestException catch (e) {
      reportError(L10n.tr('chatui.s49'), e, retry: () => loadSessions());
      notifyListeners();
    }
  }

  /// 抽屉「显示已归档」开关：打开时懒加载归档清单（桥只给归档列表，
  /// 且没有恢复接口——这里不做假的「恢复」按钮）。
  Future<void> setShowArchived(bool value) async {
    if (showArchived == value) return;
    showArchived = value;
    notifyListeners();
    if (value) await loadArchivedSessions();
  }

  Future<void> loadArchivedSessions() async {
    if (loadingArchived) return;
    loadingArchived = true;
    notifyListeners();
    try {
      archivedSessions = await _gateway.sessions(archived: true);
    } on RequestException catch (e) {
      reportError(
        L10n.tr('chatui.s48'),
        e,
        retry: () => loadArchivedSessions(),
      );
    } finally {
      loadingArchived = false;
      notifyListeners();
    }
  }

  /// 该会话是否置顶（抽屉长按菜单据此显示「置顶/取消置顶」）。
  bool isSessionPinned(String sessionId) =>
      pinnedSessionIds.contains(sessionId);

  /// 该会话是否被本地标记未读（行尾圆点 / unread 筛选据此判断）。
  bool isSessionUnread(String sessionId) =>
      unreadSessionIds.contains(sessionId);

  /// 宿主是否提供阅读记录（能力位 `session-read-v1`）；老桥为 false，
  /// 未读继续用本地 [unreadSessionIds]。
  bool get sessionReadSupported =>
      _gateway.hasCapability(DsCapabilities.sessionRead);

  void _onSessionReadFrame(SessionReadFrame frame) {
    switch (frame) {
      case SessionReadBaseline(:final items):
        // 订阅首帧是宿主真值：整体替换本地集合（老桥从不发这一帧）。
        final unread = <String>{
          for (final s in items)
            if (s.isUnread) s.sessionId,
        };
        if (setEquals(unread, unreadSessionIds)) return;
        unreadSessionIds
          ..clear()
          ..addAll(unread);
        notifyListeners();
      case SessionReadChanged(:final state):
        final changed = state.isUnread
            ? unreadSessionIds.add(state.sessionId)
            : unreadSessionIds.remove(state.sessionId);
        if (changed) notifyListeners();
      case SessionReadEnded(:final reason):
        // closed 等 WS 重连时由 hello 重新订阅；unavailable 表示内核没这服务。
        DshLog.w('ui session-read end reason=$reason');
    }
  }

  /// 事件流里最新的轮次；拿不到返回 null，调用方跳过。
  ///
  /// **不能找 `user/message`**：真机实测（2026-12-13，客户端 1.0.64 + 内核
  /// 0.3.0-rc.1）它的 `data` 是 `{role, id, source, content}`，**没有 `turn`**
  /// （`[mark] userEvent=... data: {role: user, id: vision-router-projection-...}`）。
  /// 带轮次的是 `turn/start` / `turn/end`（`data: {turn: 1}`）。照 `user/message`
  /// 找的写法恒为 null，于是「打开会话」永远不发 mark，宿主侧一直记着未读 ——
  /// 表现为「点开能清、重启 App 又全变未读」。见 [latestTurnOf] 的用例。
  int? latestTurn() => latestTurnOf(rawEvents);

  /// 通知宿主「已读到最后一条用户消息的轮次」；能力位缺席或无轮次则不发。
  void _markSessionRead(String sid) {
    if (!sessionReadSupported) return;
    final turn = latestTurn();
    if (turn == null) return;
    _gateway.sendRawFrame({
      'type': 'session-read-mark',
      'sessionId': sid,
      'mark': {'type': 'read', 'throughTurn': turn},
    });
  }

  /// 标记未读：已读/重复标记都直接返回，避免无意义重建。
  void markSessionUnread(String sessionId) {
    if (sessionId.isEmpty || !unreadSessionIds.add(sessionId)) return;
    notifyListeners();
  }

  /// 清除未读（打开会话、用户回来看到内容时调用）。
  void clearSessionUnread(String sessionId) {
    final removed = unreadSessionIds.remove(sessionId);
    // 只有当前会话能算出轮次；别的会话跳过 mark（不瞎猜）。
    if (sessionId == this.sessionId) _markSessionRead(sessionId);
    if (removed) notifyListeners();
  }

  /// 从 workspace 清单拉一次置顶集合（内核真值）。
  ///
  /// 失败只记日志不冒泡：抽屉初始化/归档后顺手刷新，拉不到不该打断主流程，
  /// 本地已有的置顶集合继续用（下次成功再对齐）。
  Future<void> refreshPinnedSessions() async {
    try {
      final listing = await _gateway.workspaceListing();
      final pins = listing.pinnedSessionIds;
      // 桥 2.19 起 workspaces 帧恒带 pinnedSessionIds；旧桥字段缺席。
      // 字段缺席 != 用户清空了置顶：保留本地那份，别用空集合把它擦掉。
      if (pins != null) {
        pinnedSessionIds = pins.toSet();
        notifyListeners();
      }
    } on RequestException catch (e) {
      DshLog.w('ui pinned sessions refresh failed ${e.code}');
    }
  }

  /// 置顶 / 取消置顶（内核 workspace/pinSession|unpinSession）。
  ///
  /// 成功后用应答里的置顶集合即时更新，再拉一次 workspace 清单对齐其他端
  /// 的并发修改；失败抛 [RequestException]，由调用方（长按菜单）弹 SnackBar
  /// 说明原因，不静默。
  Future<void> setSessionPinned(String sessionId, bool pinned) async {
    final ids = await _gateway.pinWorkspaceSession(sessionId, pinned: pinned);
    pinnedSessionIds = ids;
    notifyListeners();
    await refreshPinnedSessions();
  }

  /// 批量归档（抽屉多选）。逐条调桥的单条归档，部分失败继续跑完并计数。
  ///
  /// 当前会话被归档时切到新对话；成功后刷新会话清单与置顶集合
  /// （内核归档会顺手摘掉置顶）。失败项只记日志，由返回值让 UI 报数。
  Future<BatchArchiveResult> archiveSessions(Iterable<String> ids) async {
    final targets = <String>{
      for (final id in ids)
        if (id.isNotEmpty) id,
    };
    if (targets.isEmpty) {
      return const BatchArchiveResult(archived: 0, failed: 0);
    }
    var archived = 0;
    var failed = 0;
    var archivedCurrent = false;
    for (final id in targets) {
      try {
        await _gateway.archiveSession(id);
        // 会话没了，它那份输入草稿也一并清掉（草稿只在内存里，留着占位），
        // 未读记账同 id 也失效（归档区不会再给已归档的已读会话点圆点）。
        composerDrafts.clearDraft(id);
        unreadSessionIds.remove(id);
        archived++;
        if (sessionId == id) archivedCurrent = true;
      } on RequestException catch (e) {
        failed++;
        DshLog.w('ui batch archive failed sid=$id ${e.code}');
      }
    }
    if (archivedCurrent) await newChat();
    if (archived > 0) {
      await loadSessions();
      await refreshPinnedSessions();
    }
    return BatchArchiveResult(archived: archived, failed: failed);
  }

  /// 按 id 打开会话（通知点击用）：先查已加载列表，没命中就重拉一次；
  /// 还找不到就按最小会话对象打开（bridge 会补齐投影/历史）。
  Future<void> openSessionById(String id) async {
    if (id.isEmpty || id == sessionId) return;
    for (final s in sessions) {
      if (s.id == id) return openSession(s);
    }
    await loadSessions();
    for (final s in sessions) {
      if (s.id == id) return openSession(s);
    }
    await openSession(
      DshSession(
        id: id,
        rootId: '',
        updatedAt: 0,
        running: false,
        blank: false,
      ),
    );
  }

  Future<void> openSession(DshSession s) async {
    // 命令卡只活在执行它的那一次会话里：进会话即清，切走也不带走
    // （真机 2026-11-23：命令结果卡跨会话串台，只有重进会话才消失）。
    commandCards.remove(s.id);
    // 粘性收起条属于当前会话的展开块：换会话必须清空，否则旧块的 entry
    // 闭包指向已 dispose 的 widget，isExpanded() 仍 true → 顶栏挂着旧标题、
    // 点「收起」调到旧 widget 关不掉（真机 2026-12-20 反馈）。
    clearStickyCollapse();
    // 打开即视为已读（本地未读记账；随后的 notifyListeners 会刷新抽屉圆点）。
    unreadSessionIds.remove(s.id);
    sessionId = s.id;
    // 旧会话的发送回执/事件还在路上：切走后一律不认。
    // 不这么做时，A 在执行的 delta/committed 仍会因为 _pendingSessionId
    // 指回 A 而写进 B 页；而历史重拉又会拿 B 的 fresh 和 A 的 messages
    // 做 merge，把 A 的旧消息当「已翻出来的更早历史」保留下来。
    _pendingSessionId = null;
    // 切会话必须先清 messages：reloadChatHistory 会把 previous 里 seq 更小的
    // 消息当同会话旧页保留。B 的 fresh 首条 seq 若大于 A 的旧消息，A 的
    // 历史就会被整段前置到 B 页（真机：执行中的会话切到别的会话，看到的是
    // 执行中会话的历史）。
    // 上一屏快照：先上屏再刷新（stale-while-revalidate）。大会话的 history
    // 往返是打开慢的主因（2026-11-27 真机：从抽屉点大会话要等 1–4 秒），
    // 而用户刚看过的最后一屏就在手边，没有理由再等一次网络。
    final snapshot = HistorySnapshotCache.instance.take(s.id);
    messages = [];
    historyRequestId++; // 作废 A 的历史请求；下一次 reload 会拿到新代次
    // 切会话先清空原始事件/投影：防止上一会话的团队/TODO 串台
    // （reloadHistory 里 projections 缺席时会保留上一份）。
    rawEvents = [];
    projections = null;
    sessionTasks = null;
    turnOutline = const [];
    turnOutlineAsOfSeq = null;
    timeline = null;
    timelineAsOfSeq = null;
    lastSubscribedSessionId = '';
    goalActivation = '';
    compactHistoryPrefetch = null;
    historyHasMore = false;
    loadingOlder = historyPageJustLoaded = historyTruncated = false;
    queue = const [];
    // 流式缓冲一并清（2026-11-15 反馈）：A 会话执行中切到 B，残留的
    // streamReasoning/streamText 会以流式正文挂在 B 页
    // 尾部——「深度思考未按照对应会话显示」正是这个残留；若 B 也在执行，
    // B 的 delta 追加在 A 残留后面，两段内容混在一起。切回 A 时缓冲从零
    // 累积，与 reloadHistory 拉回的落库内容衔接、不重复。
    // newChat() 一直有 _clearStream()，openSession 漏了。
    streaming = false;
    _clearStream();
    if (snapshot != null) {
      // 快照里的消息是同一会话的最后一屏；直接铺上，后台 reload 再对齐增量。
      messages = snapshot.messages;
      rawEvents = snapshot.rawEvents;
      historyHasMore = snapshot.hasMore;
      historyTruncated = snapshot.truncated;
      projections = snapshot.projections;
    }
    loadingHistory = snapshot == null;
    // 先用加载态渲染新会话页（history 网络往返期间不显示旧会话残留，
    // 也不要把空列表误显示成「新对话」）。
    notifyListeners();
    _gateway.subscribe(s.id);
    // REST 兜底拉一次挂起提问（含内核 continued）：WS replay 只补本桥前台
    // 挂起表，内核 continued（限时提问）只有 REST 看得到。fire-and-forget，
    // 失败静默（打断换会话的代价大于漏一张兜底卡）。
    unawaited(_refreshPendingQuestions(s.id));
    try {
      await reloadHistory();
    } finally {
      // 只有仍停在这个会话时才清掉加载态；期间又切走的话由新会话接管。
      if (sessionId == s.id) {
        loadingHistory = false;
        notifyListeners();
      }
    }
    // 历史已经落库，能拿到最后一条用户消息的轮次：把宿主阅读记录推到最新。
    // 拿不到轮次就不发（不瞎猜），本地清未读已经生效。
    if (sessionId == s.id) _markSessionRead(s.id);
    unawaited(loadChatQueue(this));
    // 模型 chip 的文案跟着会话走（服务端 models 帧的 current.model）。
    // 不 await：它只是 chip 文案，别挡在「已经能读历史」之后。
    unawaited(refreshModelLabel());
  }

  /// REST 拉会话挂起提问并合流进 hitl 表（见 GatewayApi.fetchQuestions）。
  Future<void> _refreshPendingQuestions(String sessionId) async {
    try {
      hitl.mergeQuestions(await _gateway.fetchQuestions(sessionId));
    } on RequestException catch (e) {
      DshLog.w('ui pending-questions refresh failed sid=$sessionId ${e.code}');
    }
  }

  Future<void> newChat() async {
    sessionId = null;
    _pendingSessionId = null;
    historyRequestId++; // 作废上一会话仍在路上的历史应答
    loadingHistory = false; // 新对话没有待加载的历史
    streaming = false; // 生成中标记属于上一会话，不清会带成新会话的空「生成中」
    messages = [];
    commandCards.clear(); // 新对话不继承上一会话的命令卡
    clearStickyCollapse(); // 粘性收起条同样属于上一会话，新建会话一律清掉
    queue = const [];
    rawEvents = [];
    projections = null;
    sessionTasks = null;
    turnOutline = const [];
    turnOutlineAsOfSeq = null;
    timeline = null;
    timelineAsOfSeq = null;
    lastSubscribedSessionId = '';
    goalActivation = '';
    compactHistoryPrefetch = null;
    historyHasMore = false;
    loadingOlder = false;
    historyPageJustLoaded = false;
    historyTruncated = false;
    // 目录选择随新会话重置回「手机会话」默认（不沿用上次选择）。
    pendingLocation = null;
    // 模型 chip 的文案属于上一个会话：清掉（草稿保留 —— 那是给「接下来这个
    // 新会话」选的配置，newChat 不该把它丢掉）。
    modelLabel = null;
    _clearStream();
    _gateway.subscribe(null);
    notifyListeners();
  }

  Future<void> reloadHistory() =>
      reloadChatHistory(this); // 实现见 chat_history_actions.dart

  Future<void> loadOlder() => loadOlderMessages(this);

  /// 带图发送（真机反馈 2026-11-04 第 2 项 / 2026-11-21 多图）：每张图一个
  /// PromptPart.image（base64 内联，mediaType 白名单），文本可空。
  Future<void> sendWithImages(String text, List<PromptPart> images) =>
      send(text, imageParts: images);

  /// 二进制图片上传钩子。
  ///
  /// 抽成字段是因为 `uploadImageBinary` 是 `GatewayClient` 的**扩展方法**，
  /// 测试替身 override 不掉它——直接把替身挂在扩展上，测试就只能真发帧。
  /// 生产代码永远走 `_defaultImageUpload`，只有测试会替换。
  Future<ImageUploadCompleted> Function(
    Uint8List bytes, {
    required String sessionId,
    required String name,
    required String mediaType,
  })?
  _uploadImageOverride;

  /// 测试替换用；生产永远走 [_defaultImageUpload]。
  @visibleForTesting
  set uploadImage(
    Future<ImageUploadCompleted> Function(
      Uint8List bytes, {
      required String sessionId,
      required String name,
      required String mediaType,
    })
    fn,
  ) => _uploadImageOverride = fn;

  Future<ImageUploadCompleted> _uploadImage(
    Uint8List bytes, {
    required String sessionId,
    required String name,
    required String mediaType,
  }) {
    final override = _uploadImageOverride;
    if (override != null) {
      return override(
        bytes,
        sessionId: sessionId,
        name: name,
        mediaType: mediaType,
      );
    }
    return _defaultImageUpload(
      bytes,
      sessionId: sessionId,
      name: name,
      mediaType: mediaType,
    );
  }

  Future<ImageUploadCompleted> _defaultImageUpload(
    Uint8List bytes, {
    required String sessionId,
    required String name,
    required String mediaType,
  }) => _gateway.uploadImageBinary(
    bytes,
    sessionId: sessionId,
    name: name,
    mediaType: mediaType,
  );

  /// 试走一次二进制图片上传；成功返回 receiptId，失败（含宿主回落）返回 null。
  Future<String?> _tryBinaryImage(
    Uint8List bytes,
    String sessionId,
    String name,
    String mediaType,
  ) async {
    try {
      final uploaded = await _uploadImage(
        bytes,
        sessionId: sessionId,
        name: name,
        mediaType: mediaType,
      );
      final receiptId = uploaded.receiptId;
      if (uploaded.needsInlineFallback || receiptId == null) return null;
      DshLog.w('ui image binary ok $name -> $receiptId');
      return receiptId;
    } on RequestException catch (e) {
      DshLog.w('ui image binary FAIL ${e.code} ${e.message}');
      return null;
    }
  }

  Future<void> send(
    String text, {
    List<PromptPart>? imageParts,
    List<TextAttachment>? textFiles,
  }) async {
    final trimmed = text.trim();
    // 纯图/纯附件无文字也允许发（它们是完整消息内容）；都空才忽略。
    final hasImages = imageParts != null && imageParts.isNotEmpty;
    final hasFiles = textFiles != null && textFiles.isNotEmpty;
    if (trimmed.isEmpty && !hasImages && !hasFiles) return;
    // 单题提问挂着且无图片：这段文字就是答案，不再发成新一轮提问。
    final pendingQuestion = imageParts == null || imageParts.isEmpty
        ? singleOpenQuestion
        : null;
    if (pendingQuestion != null && trimmed.isNotEmpty) {
      await _answerSingleQuestion(pendingQuestion, trimmed);
      return;
    }
    // 不再因 streaming 直接拒绝：运行中再发由「繁忙发送模式」决定语义
    // （对照 companion ComposerSendPolicy：queue 排队 / steer 插话）。
    lastError = null;
    // 气泡文案：用户打了字就显示字；纯图/纯附件不塞占位文案 —— 图片与
    // 附件卡自己就能说明「发了什么」（2026-12-12：占位 [附件] 让用户以为
    // 文件没发出去）。两者都没有时仍兜一句，避免空气泡。
    final userText = trimmed.isNotEmpty
        ? trimmed
        : (hasImages || hasFiles)
        ? ''
        : L10n.tr('chatui.s52');
    messages = [
      ...messages,
      ChatMessage(
        role: 'user',
        text: userText,
        // 本机乐观气泡：发出即记墙钟（用户消息下方那行时间戳用它），
        // 顺手把选中/粘贴的文件名字与大小挂上，气泡里立刻出现文件卡。
        startedAt: DateTime.now().millisecondsSinceEpoch,
        attachments: [
          for (final file in textFiles ?? const <TextAttachment>[])
            ContentFileRef(
              attachmentId: '',
              name: file.name,
              bytes: file.bytes.length,
            ),
        ],
      ),
    ];
    // 收起时机 = 下次有新消息时：发送即收起（verbose 档永不自动收起）。
    collapseOnNewInput();
    // 繁忙发送模式（对照 companion ComposerSendPolicy）：运行中再发消息时，
    // queue = 排队等当前回合结束，steer = 立即打断。设置页偏好在这里落地。
    final mode = appSettings.busySendMode == BusySendMode.steer
        ? 'steer'
        : 'queue';
    // steer 会打断当前回合：清掉流式缓冲；queue 保留当前流式显示继续跑。
    // 注意：queue 时首回合 committed 会短暂置 streaming=false，随后次回合
    // delta 再置回 true（本版本不做多回合队列跟踪，属已知简化）。
    if (!streaming || mode == 'steer') _clearStream();
    streaming = true;
    sendEpoch += 1; // 列表据此把「贴底」意图点回来（用户自己发的，必须看得见）
    maxTokensNotice = false;
    notifyListeners();
    // 发送期间用户可能切走：这个值在 try 外声明，catch 里也能判断回执属不属于当前视图。
    String? viewSessionId = sessionId;
    try {
      DshLog.w('ui send start sid=$sessionId mode=$mode');
      // 建会话通道：选了目录走 session-create{rootId,cwd}；否则落手机工作区。
      // 模式（Agent 预设）随 session-create 的 agentPreset 字段下发
      // （bridge ws-sessions.ts:49-95 支持该字段）。
      if (sessionId == null && pendingLocation != null) {
        final loc = pendingLocation!;
        final sid = await _gateway.createSessionAt(
          rootId: loc.rootId,
          cwd: loc.cwd,
          agentPreset: setup.agentPresetId,
        );
        DshLog.w('ui pre-created session $sid at ${loc.cwd}');
        sessionId = sid;
        _pendingSessionId = sid;
        pendingLocation = null; // 目录已定死，随会话落位。
        await applySetupTo(sid);
      } else if (sessionId == null) {
        final wsId = await ensureMobileWorkspace(_gateway, _mobileWorkspaceId);
        if (wsId != null) {
          try {
            final sid = await _gateway.createSessionInWorkspace(
              wsId,
              agentPreset: setup.agentPresetId,
            );
            DshLog.w('ui pre-created session $sid in workspace $wsId');
            _mobileWorkspaceId = wsId;
            sessionId = sid;
            _pendingSessionId = sid;
            await applySetupTo(sid);
          } on RequestException catch (e) {
            // 建会话失败不阻断发消息：退回 message 帧自动建（落未分组）。
            DshLog.w('ui pre-create session FAIL ${e.code}');
          }
        }
      }
      // 发送期间用户可能已经切到别的会话：请求仍落在发送时那个会话，
      // 但回执不能把当前视图抢回去，也不能把 follow 流重订到旧会话。
      viewSessionId = sessionId;
      // 粘贴附件：先上传换 receiptId（file-upload-* 帧要会话号），再随
      // message 的 content 一起发。上传失败按发送失败处理，不静默丢附件。
      final fileParts = <PromptPart>[];
      if (hasFiles) {
        final uploadSid = sessionId ?? await ensureSessionOpen();
        if (uploadSid == null || uploadSid.isEmpty) {
          throw RequestException('NO_SESSION', L10n.tr('chatui.s53'));
        }
        for (final file in textFiles) {
          final receiptId = await uploadAttachmentWs(
            _gateway,
            sessionId: uploadSid,
            name: file.name,
            bytes: file.bytes,
          );
          DshLog.w('ui attachment uploaded ${file.name} -> $receiptId');
          fileParts.add(PromptPart.file(receiptId));
        }
      }
      // 大图三级降级（2026-12-18）：①原图走二进制 → ②压成 JPEG 质量 80 再走二进制
      // → ③走附件分片（512MB）→ ④内联 base64 兜底。任一级成功即停；失败不报错、
      // 也不让用户重发。老桥没有二进制通道时直接落内联（仍受 12MB content 限制）。
      final binaryImages = <PromptPart>[];
      final inlineImages = <PromptPart>[];
      if (hasImages) {
        final uploadSid = sessionId ?? await ensureSessionOpen();
        final sidOk = uploadSid != null && uploadSid.isNotEmpty;
        final binaryUsable = sidOk && _gateway.imageBinaryEnabled;
        final attachmentUsable = sidOk && _gateway.hasFrame('file-upload-open');
        for (final part in imageParts) {
          final name = part.name ?? 'image';
          final mediaType = part.mediaType ?? 'image/png';
          final original = base64Decode(part.data ?? '');

          // ① 原图直发（不压缩）
          if (binaryUsable) {
            final receipt = await _tryBinaryImage(original, uploadSid, name, mediaType);
            if (receipt != null) {
              binaryImages.add(PromptPart.file(receipt));
              continue;
            }
            // ② 压缩 80% 再试二进制
            final compressed = compressImageForSend(original, quality: 80);
            if (compressed != null) {
              final receipt2 = await _tryBinaryImage(compressed, uploadSid, name, 'image/jpeg');
              if (receipt2 != null) {
                binaryImages.add(PromptPart.file(receipt2));
                continue;
              }
            }
          }

          // ③ 附件分片（不受 12MB content 上限）
          if (attachmentUsable) {
            try {
              final receipt = await uploadAttachmentWs(
                _gateway,
                sessionId: uploadSid,
                name: name,
                bytes: original,
              );
              binaryImages.add(PromptPart.file(receipt));
              continue;
            } on RequestException catch (e) {
              DshLog.w('ui image attachment FAIL ${e.code} ${e.message}');
            }
          }

          // ④ 内联 base64 兜底
          inlineImages.add(part);
        }
      }
      final allParts = [...binaryImages, ...inlineImages, ...fileParts];
      final contentParts = allParts.isEmpty ? null : allParts;
      final parts = [
        if (trimmed.isNotEmpty) PromptPart.text(trimmed),
        ...?contentParts,
      ];
      // 通道选择（真机反馈 2026-11-28：相册原图 base64 后 2.5–9 MB，恒超桥默认
      // 1 MiB maxFrameBytes → 本地预检直接拦死）。判据用整帧字节数而不是图片
      // 字节数；超了**一开始**就走 REST 大消息通道，不是 WS 失败再回退（先发
      // 大帧必然换来一次 close(1009)，白付一个往返还多编码一遍）。
      final frameBytes = messageFrameBytes(
        parts,
        mode: mode,
        clientTimeZone: DshDevice.ianaZone,
        sessionId: sessionId,
      );
      final String? sid;
      if (frameBytes > _gateway.frameLimitBytes) {
        if (frameBytes > restMessageLimitBytes) {
          throw RequestException(
            'PAYLOAD_TOO_LARGE',
            gatewayRestMessageLimitHint(frameBytes),
          );
        }
        final restSid = sessionId ?? await ensureSessionOpen();
        if (restSid == null || restSid.isEmpty) {
          throw RequestException('NO_SESSION', L10n.tr('chatui.s54'));
        }
        DshLog.w('ui send via REST sid=$restSid frame=$frameBytes');
        await gatewaySendMessage(
          _gateway,
          sessionId: restSid,
          parts: parts,
          mode: mode,
        );
        sid = restSid;
      } else {
        sid = await _gateway.sendText(
          sessionId: sessionId,
          text: trimmed,
          mode: mode,
          contentParts: contentParts,
        );
      }
      DshLog.w('ui send done sid=$sid');
      if (sessionId != viewSessionId) {
        DshLog.w(
          'ui send reply ignored (view switched '
          '${viewSessionId ?? "new"} -> ${sessionId ?? "new"})',
        );
        _pendingSessionId = null;
        return;
      }
      if (sessionId == null && sid != null) {
        sessionId = sid;
        _pendingSessionId = sid;
      }
      // 回执已到，sessionId 已确定；不再需要 pending 兜底。
      _pendingSessionId = null;
      _gateway.subscribe(sessionId);
      DshLog.w('ui subscribed sid=$sessionId');
      final touched = sessionId;
      if (touched != null && touched.isNotEmpty) {
        _touchSessionRow(touched);
        _scheduleSessionsRefresh();
      }
    } on RequestException catch (e) {
      // 用户已切走：失败不能把错误条/流式态写到新会话上。
      if (sessionId != viewSessionId) {
        DshLog.w(
          'ui send FAIL ignored (view switched '
          '${viewSessionId ?? "new"} -> ${sessionId ?? "new"})',
        );
        _pendingSessionId = null;
        return;
      }
      _pendingSessionId = null;
      DshLog.w('ui send FAIL ${e.code} ${e.message}');
      streaming = false;
      reportError(
        L10n.tr('chatui.s55'),
        e,
        retry: () => send(text, imageParts: imageParts, textFiles: textFiles),
      );
      notifyListeners();
    }
  }

  /// 把输入条文字作为自定义答案提交（question-answer 帧；成功即本地摘卡）。
  Future<void> _answerSingleQuestion(
    PendingQuestion question,
    String text,
  ) async {
    lastError = null;
    try {
      await hitl.answerQuestion(_gateway, question, [
        QuestionAnswerItem(id: question.questions.single.id, custom: text),
      ]);
    } on RequestException catch (e) {
      reportError(
        L10n.tr('chatui.s17'),
        e,
        retry: () => _answerSingleQuestion(question, text),
      );
    }
    notifyListeners();
  }

  /// 停止当前回合（对照 companion ChatHeader 的「停止运行」）：
  /// 发 session-cancel 帧，立即收起流式显示，再重拉历史拿落库的最终状态。
  Future<void> cancelTurn() async {
    final id = sessionId;
    if (!streaming || id == null || id.isEmpty) return;
    streaming = false;
    // 用户点停止也要留住已经写的正文（endStream 先固化再清缓冲）。
    endStream();
    lastError = null;
    notifyListeners();
    try {
      await _gateway.cancelTurn(id);
      await reloadHistory();
    } on RequestException catch (e) {
      reportError(L10n.tr('chatui.s56'), e, retry: () => cancelTurn());
      notifyListeners();
    }
  }

  /// 确保当前有会话可挂（IKX5MV：斜杠命令必须带 sessionId 才能派发）。
  ///
  /// 新对话（sessionId 为空）里发宿主斜杠命令时先建会话，路径与
  /// send() 的预建通道一致：选了目录 → session-create{rootId,cwd}；否则
  /// 手机工作区 → session-create{workspaceId}；老桥没工作区 → 未分组兜底。
  /// 返回建好/已有的会话 id；建不出来返回 null（调用方给错误卡，别静默）。
  Future<String?> ensureSessionOpen() async {
    final existing = sessionId;
    if (existing != null && existing.isNotEmpty) return existing;
    String? sid;
    try {
      if (pendingLocation != null) {
        final loc = pendingLocation!;
        sid = await _gateway.createSessionAt(
          rootId: loc.rootId,
          cwd: loc.cwd,
          agentPreset: setup.agentPresetId,
        );
        pendingLocation = null; // 目录已定死，随会话落位。
      } else {
        final wsId = await ensureMobileWorkspace(_gateway, _mobileWorkspaceId);
        if (wsId != null) {
          sid = await _gateway.createSessionInWorkspace(
            wsId,
            agentPreset: setup.agentPresetId,
          );
          _mobileWorkspaceId = wsId;
        } else {
          // 老桥没有工作区概念：建到默认位置（未分组），不阻挠命令派发。
          sid = await _gateway.createSessionAt(
            agentPreset: setup.agentPresetId,
          );
        }
      }
    } on RequestException catch (e) {
      DshLog.w('ui ensure-session FAIL ${e.code}');
      reportError(L10n.tr('chatui.s57'), e, retry: () => ensureSessionOpen());
      notifyListeners();
      return null;
    }
    if (sid.isEmpty) return null;
    sessionId = sid;
    _pendingSessionId = sid;
    _gateway.subscribe(sid);
    notifyListeners();
    unawaited(loadSessions());
    await applySetupTo(sid);
    return sid;
  }

  /// 执行斜杠命令（实现见 chat_command_actions.dart）。
  Future<void> runCommand(String line) => runChatCommand(this, line);

  /// 「重新生成」：重发上一条用户正文（实现见 chat_command_actions.dart）。
  Future<void> regenerateAt(int index) => regenerateChatAt(this, index);

  Future<void> retryLast() => retryChatLast(this);

  /// 「从此消息分叉」：调用 `fork{atSeq}`（bridge ws-sessions.ts handleFork），
  /// 新会话建好后切过去。seq 是消息落库序号；流式临时消息（seq<0）没有
  /// 可定位的服务端位置，UI 不提供入口，这里也直接拒绝。
  Future<void> forkAt(int seq) async {
    final id = sessionId;
    if (id == null || id.isEmpty || seq < 0) {
      DshLog.w('ui fork skipped sid=$id atSeq=$seq');
      return;
    }
    lastError = null;
    try {
      final forked = await _gateway.forkSession(id, atSeq: seq);
      DshLog.w('ui fork sid=$id atSeq=$seq -> $forked');
      await loadSessions();
      await openSessionById(forked);
    } on RequestException catch (e) {
      reportError(L10n.tr('chatui.s58'), e, retry: () => forkAt(seq));
      notifyListeners();
    }
  }

  /// 工具调用实时缓冲（桥 fdb85da 工具帧 → preparing/running/结果三态；
  /// committed 后由 reloadHistory 的持久化过程组覆盖，_clearStream 清空）。
  final StreamingToolBuffer _toolBuffer = StreamingToolBuffer();

  /// 流式工具合成过程组（空缓冲回 null；列表装配层据此插流式过程组）。
  ChatMessage? get streamingProcess => _toolBuffer.processMessage;

  /// 「回答被截断」提示（官方：轮结束 reason=max-tokens 时置位，列表装配
  /// 层渲染提示行；新轮 turn.start 或 send() 复位）。
  bool maxTokensNotice = false;

  /// 只清正文流式缓冲，不动工具行缓冲——中途 committed（正文已落库）时
  /// 工具仍在转（内核先提交无正文消息，工具跑完才出最终正文）。
  void clearStreamText() {
    streamText = '';
    streamReasoning = '';
    _held.clear();
  }

  /// 已 committed、但接替它的历史还没到屏的正文分段（见 [holdStreamText]）。
  ///
  /// 内核一轮里会提交**多条** assistant 消息，中途那条也可能带正文
  /// （真机 2026-12-01：seq33 带正文 + 工具调用，seq40 才是最终回答，
  /// 间隔 11.4s）。committed 只是「已落库」，替换它的 `reloadHistory()`
  /// 还要一次网络往返——旧实现在 committed 当帧就 `clearStreamText()`，
  /// 于是正文先上屏、随即凭空消失，等历史回来才重新出现，用户看到的是
  /// 「回答出来了又被收回去」。改为：committed 时只记下「已落库到正文第
  /// 几个字符」，流式缓冲照旧留在屏上；等重拉回来的历史真的含这条正文，
  /// 再把这一段前缀摘掉（[settleStreamTextIfCommitted]），失败则保留。
  ///
  /// 一轮里可能**连读提交两次**（seq33 带正文 + 工具调用，工具跑完 seq40
  /// 又带正文），所以按分段记：每段一个 seq 与它在 [streamText] 里的结束
  /// 位置。只用单个 seq 记的话，第二次 hold 会覆盖第一次——历史只回了后
  /// 一条时前一段会被一并摘掉，正文照样丢（2026-12-01 复查发现）。
  final List<_HeldSegment> _held = <_HeldSegment>[];

  /// committed（带正文）时调用：记下此刻正文长度作为「已落库前缀」。
  ///
  /// 不清空、不打断渲染；之后的 delta 继续追加（内核中断续写时属同一段
  /// 正文的下一条消息，历史到屏后前缀与本段会各自归位）。
  void holdStreamText(int seq) {
    final textEnd = streamText.length;
    final reasoningEnd = streamReasoning.length;
    if (_held.isNotEmpty && _held.last.seq == seq) {
      // 同一个 seq 重新提交（重发/重放）：位置更新为最新，不新增分段。
      _held[_held.length - 1] = _HeldSegment(seq, textEnd, reasoningEnd);
      return;
    }
    _held.add(_HeldSegment(seq, textEnd, reasoningEnd));
  }

  /// reloadHistory 换上 messages 后调用：历史里已经有这条 committed 正文
  /// 才把已落库的前缀从流式缓冲里摘掉；没有（页被裁剪 / 404 / 只拿到更早
  /// 的页）就继续攥着，宁可重复显示也不要凭空消失。
  ///
  /// 只从**最早那段**往前摘：分段是前缀关系，跳过没接住的段去摘后一段会
  /// 把 buffer 从中间剪一段，屏上正文会错位。
  void settleStreamTextIfCommitted() {
    var dropped = 0;
    while (_held.isNotEmpty) {
      final seg = _held.first;
      // 只认同一个 seq：committed 帧的 seq 就是服务端序号，历史里若有这条
      // 正文必是同一个 seq。放宽到 `>=` 会在「这页只截到后面的消息」时把
      // 仍在屏上的正文误判为已接住而摘掉——正是要避免的丢失。
      final settled = messages.any(
        (m) =>
            m.role == 'assistant' &&
            m.seq == seg.seq &&
            m.text.trim().isNotEmpty,
      );
      if (!settled) break;
      dropped = seg.textEnd;
      final droppedReasoning = seg.reasoningEnd;
      _held.removeAt(0);
      for (var i = 0; i < _held.length; i++) {
        final rest = _held[i];
        _held[i] = _HeldSegment(
          rest.seq,
          rest.textEnd - dropped,
          rest.reasoningEnd - droppedReasoning,
        );
      }
      streamText = _tailAfter(streamText, dropped);
      streamReasoning = _tailAfter(streamReasoning, droppedReasoning);
    }
  }

  /// 轮结束时调用：还没被历史接住的流式正文就地固化成本地消息。
  ///
  /// `streaming=false` 会让流式行整行消失，若此时正文还攥在 buffer 里
  /// （历史没拉回来 / 页被裁剪 / 404），用户看到的就是「答完了，正文也没了」。
  /// 固化时用已 committed 的 seq 作消息序号：下次历史真带上这条时，
  /// `mergeRefreshedHistory` 按 seq 用服务端版本替换掉它，不会重复。
  ///
  /// 多段未接住时按段各固化一条（段与段是不同 seq 的不同正文）；最后一段
  /// 兜到 buffer 末尾，收下 committed 之后继续流出来的尾巴。
  void flushHeldStreamText() {
    if (_held.isEmpty) return;
    final tailText = streamText;
    final tailReasoning = streamReasoning;
    final segments = List<_HeldSegment>.of(_held);
    _held.clear();
    streamText = '';
    streamReasoning = '';
    final now = DateTime.now().millisecondsSinceEpoch;
    final added = <ChatMessage>[];
    var prevTextEnd = 0;
    var prevReasoningEnd = 0;
    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      final isLast = i == segments.length - 1;
      // 分段记的是**累计**结束位置：本段正文 = [上一段结尾, 本段结尾)。
      // 最后一段兜到 buffer 末尾：committed 之后继续流出来、还没被历史接住
      // 的尾巴也归它，不能因为「本段结尾就是 hold 那一刻的长度」而被截掉。
      final text = isLast
          ? _sliceRange(tailText, prevTextEnd, tailText.length)
          : _sliceRange(tailText, prevTextEnd, seg.textEnd);
      final reasoning = isLast
          ? _sliceRange(tailReasoning, prevReasoningEnd, tailReasoning.length)
          : _sliceRange(tailReasoning, prevReasoningEnd, seg.reasoningEnd);
      prevTextEnd = seg.textEnd;
      prevReasoningEnd = seg.reasoningEnd;
      if (text.trim().isEmpty && reasoning.trim().isEmpty) continue;
      final exists = messages.any(
        (m) =>
            m.role == 'assistant' &&
            m.seq == seg.seq &&
            m.text.trim().isNotEmpty,
      );
      if (exists) continue;
      added.add(
        ChatMessage(
          role: 'assistant',
          text: text.trim(),
          reasoning: reasoning.trim(),
          seq: seg.seq,
          finishedAt: now,
          localEcho: true,
        ),
      );
    }
    if (added.isEmpty) return;
    messages = [...messages, ...added];
  }

  /// 取 [s] 的 [start, end) 区间（越界夹取，不抛）。
  static String _sliceRange(String s, int start, int end) {
    if (end <= start) return '';
    final from = start < 0 ? 0 : (start > s.length ? s.length : start);
    final to = end > s.length ? s.length : end;
    if (to <= from) return '';
    return s.substring(from, to);
  }

  /// 取 [s] 在 [offset] 之后的部分（offset 越界时从尾部截断，不抛）。
  static String _tailAfter(String s, int offset) {
    if (offset <= 0) return s;
    if (offset >= s.length) return '';
    return s.substring(offset);
  }

  /// reloadHistory 后按 callId 去掉已持久化的流式工具行，防止同一工具
  /// 「流式行 + 持久过程组」双份渲染（缓冲清空后 streamingProcess 为 null）。
  void dropPersistedToolRows() {
    final ids = <String>{
      for (final m in messages)
        for (final c in m.toolCalls)
          if (c.callId.isNotEmpty) c.callId,
    };
    _persistedCallIds = ids;
    _toolBuffer.dropPersisted(ids);
  }

  /// 已持久化的工具 callId（reloadHistory 后由持久过程组承载的集合）：
  /// 内核先提交无正文消息再执行工具，随后 tool/call 帧才到——缓冲行已被
  /// dropPersisted 清掉，迟到帧若重建行会出现「持久组 + 流式组」双份。
  Set<String> _persistedCallIds = const {};

  /// 该 callId 是否已由持久化消息承载（持久过程组渲染，缓冲不再重复建行）。
  bool isPersistedToolCall(String callId) =>
      callId.isNotEmpty && _persistedCallIds.contains(callId);

  /// 网关事件分派（chat_state_events.dart）用的 notifyListeners 转发——
  /// 顶层函数调用 ChangeNotifier.protected 成员会触发 lint，收进实例方法。
  void _notify() => notifyListeners();

  void _clearStream() {
    clearStreamText();
    _toolBuffer.clear();
  }

  /// 轮结束：先把还没被历史接住的正文固化成消息，再清流式缓冲。
  ///
  /// 直接 `_clearStream()` 会让「答完了正文也消失」（streaming=false 后
  /// 流式行整行不再渲染，而历史可能还没拉回来）。
  void endStream() {
    flushHeldStreamText();
    _clearStream();
  }

  /// 服务端统计投影（`session-stats` 帧：sessionStats/tokenUsage/contextPressure）。
  /// null = 没拉过，或桥太老（< 2.12 没有这一帧，回 UNKNOWN_TYPE）。
  Map<String, dynamic>? serverStats;

  /// 拉服务端统计（统计 Sheet 打开时调；失败静默回落本地估算）。
  Future<void> loadServerStats() async {
    final id = sessionId;
    if (id == null || id.isEmpty) return;
    try {
      serverStats = await _gateway.sessionStats(id);
      notifyListeners();
    } on RequestException catch (e) {
      DshLog.w('ui session-stats failed ${e.code}');
      notifyListeners();
    }
  }

  void _onGatewayState(GatewayState s) {
    if (s == GatewayState.authFailed) {
      // 4001 吊销 / 令牌失效：只有重新配对能恢复，别让用户干等重连。
      lastError = L10n.tr('chatui.s59');
    }
    if (s == GatewayState.ready) {
      // 断线重连成功：重拉会话与当前历史（resync 兜底）。
      loadSessions();
      reloadHistory();
    }
    notifyListeners();
  }

  // ---- HITL 动作（问答 / 审批；实现见 chat_hitl_actions.dart）----

  Future<void> answerQuestion(
    PendingQuestion question,
    List<QuestionAnswerItem> answers,
  ) => submitChatAnswer(this, question, answers);

  Future<void> cancelQuestion(PendingQuestion question) =>
      skipChatQuestion(this, question);

  Future<void> decideApproval(PendingApproval approval, bool allow) =>
      decideChatApproval(this, approval, allow);

  /// 发送成功后把该会话挪到列表最前（抽屉顺序 = 最近使用）。
  ///
  /// 桥只保留「未归档会话」列表且按 updatedAt 排序，但服务端列表更新有
  /// 3 秒缓存（sessions 端点），刚发完就重拉往往还是旧顺序 —— 所以先本地
  /// 排前，再延迟对齐服务端。
  void _touchSessionRow(String sid) {
    final i = sessions.indexWhere((s) => s.id == sid);
    if (i < 0) return;
    final updated = sessions[i].withUpdatedAt(
      DateTime.now().millisecondsSinceEpoch,
    );
    final next = [...sessions]
      ..removeAt(i)
      ..insert(0, updated);
    sessions = next;
    notifyListeners();
  }

  Timer? _sessionsRefreshTimer;

  /// 发送成功后 3.5 秒对齐服务端会话顺序（避开桥 sessions 的 3 秒缓存）。
  void _scheduleSessionsRefresh() {
    _sessionsRefreshTimer?.cancel();
    _sessionsRefreshTimer = Timer(const Duration(milliseconds: 3500), () {
      _sessionsRefreshTimer = null;
      loadSessions();
    });
  }

  Timer? _toolRefreshTimer;

  void _scheduleToolRefresh() {
    if (_toolRefreshTimer?.isActive ?? false) return;
    _toolRefreshTimer = Timer(const Duration(milliseconds: 800), () {
      _toolRefreshTimer = null;
      reloadHistory();
    });
  }

  /// 未选会话（空态）时忽略一切推送——否则 bridge「连接即重放」其它会话的
  /// 活跃事件会串台到手机 UI（官方空态也不显示任何进行中的流）。
  /// 已选会话时：等于当前会话，或等于发送中待确认的会话（sent 应答前的 delta）。
  bool _isCurrent(String sid) =>
      (sessionId != null && sessionId!.isNotEmpty) &&
      (sid == sessionId || sid == _pendingSessionId);

  /// 事件入口：先做未读记账，再交给 chat_state_events 的事件状态机。
  ///
  /// 未读必须**早于**状态机里的「是否当前会话」早退判断：别的会话跑完一轮
  /// 而用户正在看这页时，抽屉要给那条会话点未读；当前会话则保持已读。
  /// 只看 turn.end / turn.failed 两类真实收尾，不看历史回放（否则启动即全未读）。
  void _handleGatewayEvent(GatewayEvent event) {
    if (event is TurnEndedEvent) {
      const abortKinds = {'aborted', 'interrupted', 'error'};
      if (!_isCurrent(event.sessionId) &&
          !abortKinds.contains(event.reasonKind)) {
        markSessionUnread(event.sessionId);
      }
    } else if (event is TurnFailedEvent) {
      if (!_isCurrent(event.sessionId)) {
        markSessionUnread(event.sessionId);
      }
    }
    _onGatewayEvent(this, event);
  }

  @override
  void dispose() {
    _toolRefreshTimer?.cancel();
    _sessionsRefreshTimer?.cancel();
    _sub?.cancel();
    _stateSub?.cancel();
    _readSub?.cancel();
    appSettings.removeListener(notifyUi);
    super.dispose();
  }
}

/// 对「宿主暂时没回话」类错误重试两次（600/1200 ms 退避）。
///
/// 桥侧已把内核 `rpc/timeout` 归一成可重试的 `TIMEOUT`（2026-11-27）：慢盘、
/// 长回合、上百会话时 `sessions.list` 偶尔会顶到上限，一秒后再问通常就回了。
/// 只在 TIMEOUT/retryable 上重试，鉴权/参数错误不重试。
Future<T> _retryTransient<T>(
  Future<T> Function() run, {
  int attempts = 2,
}) async {
  for (var i = 0; ; i++) {
    try {
      return await run();
    } on RequestException catch (e) {
      final transient = e.code == 'TIMEOUT' || e.retryable;
      if (!transient || i >= attempts) rethrow;
      await Future<void>.delayed(Duration(milliseconds: 600 * (i + 1)));
    }
  }
}

/// 流式正文里「已 committed」的一段（[ChatState.holdStreamText]）。
///
/// [textEnd]/[reasoningEnd] 是**累计**结束位置（相对当时的 streamText /
/// streamReasoning），不是本段长度：一轮里可能连续提交多次，分段之间靠
/// 相邻位置相减还原各自正文。
class _HeldSegment {
  const _HeldSegment(this.seq, this.textEnd, this.reasoningEnd);

  /// 服务端序号（committed 帧的 seq），历史里同 seq 即视为已接住。
  final int seq;

  /// 正文累计结尾（不含）。
  final int textEnd;

  /// 思考累计结尾（不含）。
  final int reasoningEnd;
}
