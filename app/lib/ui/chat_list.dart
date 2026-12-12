// 会话列表：居中锚定的两段滚动。
//
// 结构移植自 dsh-go 的 chat_list.dart（app/lib/ui/chat/chat_list.dart）：
// 用 CustomScrollView 的 center + anchor 把列表拆成两段——
//
//   before 段：打开会话时就有的历史，**反向生长**（最新的那行贴着零滚动线，
//              更早的历史往上长）；
//   center 段：这次会话里新来的内容，**正向生长**（往下长）。
//
// 为什么这样切：反向段前插更早的历史时，老内容的「离零滚动线的距离」不变，
// 可见内容不跳位——不用再手写锚点校正。
// 不变量（探针实测，test/chat_list_geometry_test.dart）：
//   before 段的 delegate 下标 i → 行数组 rows[split-1-i]；
//   前插 n 条更早历史时，行数组头部多 n、split 同样多 n，
//   于是老内容的 delegate 下标不变 → 位置不变。
//
// anchor 由「输入条占了多高」推出：零滚动线落在视口底部往上
// (视口高 - 输入条高) 的位置，正文视口的底部因此和输入条上沿对齐。

import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../design/l10n.dart';
import '../bridge/capabilities.dart';
import '../bridge/capability_gate.dart';
import '../bridge/dlog.dart';
import '../bridge/gateway_api.dart';
import '../bridge/gateway_events.dart';
import '../bridge/history_questions.dart';
import '../bridge/models.dart';
import '../design/app_settings.dart';
import '../design/tokens.dart';
import 'chat_directory.dart';
import 'chat_directory_scan.dart';
import 'chat_expand_state.dart';
import 'chat_row_gap.dart';
import 'window_class.dart';
import 'chat_row_view.dart';
import 'quote_preview.dart';
import 'chat_rows.dart';
import 'chat_state.dart';
import 'chat_sticky_collapse.dart';
import 'scroll_follow.dart';
import 'work_steps.dart';

/// 轮尾行点按：整轮的过程组一起开合。
///
/// 组内任一已展开 → 全部收起；都没展开 → 全部展开。
void toggleTurn(ChatState state, TurnRange turn) {
  final keys = <String>[];
  for (var i = turn.start + 1; i < turn.end; i++) {
    final m = state.messages[i];
    if (m.isProcess) keys.add(processGroupKeyOf(m));
  }
  var anyOpen = false;
  for (final key in keys) {
    if (state.isGroupExpanded(key)) {
      anyOpen = true;
      break;
    }
  }
  for (final key in keys) {
    state.toggleProcessGroup(key, open: !anyOpen);
  }
}

/// 会话列表。
class ChatList extends StatefulWidget {
  const ChatList({
    super.key,
    required this.state,
    required this.colors,
    this.onToggleTurn,
  });

  final ChatState state;
  final DsColors colors;

  /// 轮尾行点按：整轮过程组一起开合。
  final void Function(TurnRange turn)? onToggleTurn;

  @override
  State<ChatList> createState() => _ChatListState();
}

class _ChatListState extends State<ChatList> {
  final _scroll = ScrollController();

  /// before 段的 sliver key（center 段要指向它，见 CustomScrollView.center）。
  final _beforeKey = GlobalKey();
  final _centerKey = GlobalKey();

  /// 列表容器（量粘性条与标题行的相对位置用）。
  final _stackKey = GlobalKey();

  /// 粘性「想贴底」意图：只有用户真拖拽才撤销，滚回底部才恢复。
  /// 对照 companion ChatScrollDiag.kt:254-273：不用瞬时 isAtBottom 当跟随守卫，
  /// 否则流式每 token 重建列表会让 atBottom 翻 false 后永久自锁。
  bool _wantsBottom = kInitialWantsBottom;
  bool _atBottom = true;
  bool _scrolling = false;

  /// 本轮滚动开始时的可滚动长度：解冻后只在「内容真的长高了」时才补滚底，
  /// 免得把输入框为了露出光标而做的自滚拽回底部（见 shouldRepinAfterSettle）。
  double _extentAtScrollStart = 0;

  /// 上次看到的 `ChatState.sendEpoch`：变了说明用户刚点了发送。
  ///
  /// 用户往上翻历史时 `_wantsBottom` 被置 false，他自己发的消息进来也不会
  /// 触发跟随——可那条消息本来就是他发的，他要看的是它和随后的回答
  /// （2026-12-04 真机反馈「发送后不会自动拉到正文最底部，还停在原来的地方」）。
  int _seenSendEpoch = 0;

  /// 上次看到的 `ChatState.revealEpoch`：变了说明用户点了引用横幅。
  int _seenRevealEpoch = 0;

  Timer? _settleTimer;
  String? _sessionId;

  /// 派生出的行序列（行模型见 chat_rows.dart）。
  List<ChatRow> _rows = const [];
  Map<String, int> _index = const {};

  /// 这一帧真正挂在树上、带 `ValueKey<String>(row.key)` 的行。
  ///
  /// 曾经给每行配一个 GlobalKey（`_rowKeys`）好让跳转 `findRenderObject`，
  /// 但那类 key 一旦被框架「搬」到另一个 sliver（本页是上下两段
  /// `SliverList` 拼的，`_split` 一动同一行就换段），旧 sliver 的
  /// renderObject 这一帧没更新，就会报
  /// `Duplicate GlobalKey detected in widget tree`——2026-12-12 真机
  /// 21:55/21:56 连续两次，排查见 `调查报告-偶发灰块-20261212.md`。
  /// 现在改成按需遍历元素树找行：值 key 不参与框架的身份判定，搬来搬去无害。
  Map<String, BuildContext> _mountedRows() {
    final out = <String, BuildContext>{};
    final root = _stackKey.currentContext;
    if (root == null) return out;
    void visit(Element e) {
      try {
        final w = e.widget;
        if (w is KeyedSubtree) {
          final k = w.key;
          if (k is ValueKey<String>) out[k.value] = e;
        }
        e.visitChildElements(visit);
      } catch (_) {
        // 停用/失效元素（重建中途）直接跳过：跳转下一轮再说。
      }
    }
    visit(root as Element);
    return out;
  }

  /// 目录条目（按行序列指纹缓存：每条要跑一次空白折叠正则，
  /// 流式期间 build 每帧都来，不能每次现算）。
  List<ChatDirectoryEntry> _dirEntries = const [];
  Object? _dirSignature;

  /// 「读取全部轮次」向服务端扫到的提问（升序，跨会话切换即弃）。
  List<ChatDirectoryEntry> _scannedTurns = const [];
  bool _scanning = false;

  /// 目录面板订阅的快照源：翻页时面板就地刷新，不再关掉重开。
  final ValueNotifier<ChatDirectoryView> _dirFeed =
      ValueNotifier<ChatDirectoryView>(
        const ChatDirectoryView(entries: [], hasOlder: false),
      );

  /// 行级 widget 缓存：行对象、上方向距、正文列宽都没变就复用同一个 widget。
  /// 行内容来自行自身的才进缓存（ChatRow.cacheable），流式正文不进。
  final Map<
    String,
    ({ChatRow row, double gap, double columnMax, Widget widget})
  >
  _built = {};

  /// 上一批行的主键，用来判「哪些是新行」（新行播入场动画）。
  Set<String> _previousKeys = const {};

  /// 派生输入指纹：变了才重算。
  Object? _rowsSignature;

  /// 上一次派生的输入行数组（用来判前插）。
  List<ChatMessage> _previousMessages = const [];

  /// 视口高度（anchor 要用）。
  double _viewport = 0;

  /// 正文里最近一次选中的文字（选段引用的「引用」菜单项取它）。
  String _selectedText = '';

  @override
  void initState() {
    super.initState();
    _sessionId = widget.state.sessionId;
    _seenSendEpoch = widget.state.sendEpoch;
    _scroll.addListener(_onScrollPosition);
    widget.state.addListener(_onStateChanged);
    // 初始打开会话：直接滚到底（官方行为，从最新消息开始看）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void didUpdateWidget(covariant ChatList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      oldWidget.state.removeListener(_onStateChanged);
      widget.state.addListener(_onStateChanged);
      _resetForSession();
    }
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    widget.state.removeListener(_onStateChanged);
    _scroll.removeListener(_onScrollPosition);
    _scroll.dispose();
    _dirFeed.dispose();
    super.dispose();
  }

  void _resetForSession() {
    _sessionId = widget.state.sessionId;
    _wantsBottom = kInitialWantsBottom;
    _atBottom = true;
    _scrolling = false;
    _seenSendEpoch = widget.state.sendEpoch;
    _built.clear();
    _previousKeys = const {};
    // 目录：换会话后「读到的全部轮次」属于上一个会话，必须丢掉
    // （否则新会话的目录里挂着旧会话的提问）。
    _scannedTurns = const [];
    _dirEntries = const [];
    _dirSignature = null;
    _scrollToBottomDeferred(animated: false);
  }

  // ---- 判据入口（全部走 scroll_follow.dart 的可单测纯函数）----

  /// ScrollController 监听：程序滚动与用户滚动都会触发，用同一口径算 atBottom。
  void _onScrollPosition() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final atBottom = computeAtBottom(
      maxScrollExtent: pos.maxScrollExtent,
      pixels: pos.pixels,
    );
    if (atBottom != _atBottom) {
      final wasAtBottom = _atBottom;
      _atBottom = atBottom;
      // 用户滚回底部 → 恢复粘性意图（唯一恢复通道）。
      if (!wasAtBottom && atBottom) _wantsBottom = true;
      _markListDirty();
    }
    _updateSticky();
  }

  // ---- 顶部粘性收起条 ----

  /// 粘性条的显示与否：被跟踪块的标题行完全滑出视口顶后接管。
  ///
  /// 只跟一个块（用户 2026-11-30 拍板）：展开新块时旧的解除锁定但保持展开。
  void _updateSticky() {
    final state = widget.state;
    final entry = state.trackedEntry;
    if (entry == null) {
      if (state.stickyVisible) state.setStickyVisible(false);
      return;
    }
    final stackBox = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (stackBox == null) {
      if (state.stickyVisible) state.setStickyVisible(false);
      return;
    }
    // 标题行已被列表回收（滑出缓存区）：它只可能在视口上方，直接让顶栏接管。
    // 以前这里直接收顶栏，于是「滚过头」时顶栏闪没（用户 2026-12-10 反馈）。
    final anchor = entry.measureHeader(stackBox);
    if (anchor == null) {
      final visible = entry.isExpanded();
      if (visible != state.stickyVisible) state.setStickyVisible(visible);
      return;
    }
    final visible = anchor.top + anchor.height <= 0;
    if (visible != state.stickyVisible) state.setStickyVisible(visible);
  }

  /// 正文长按选区的菜单：最前面补一项「引用」，把选中片段挂到输入条上方。
  ///
  /// 选区一变就把文字存下来：菜单回调触发时选区往往已经收起。只记非空值——
  /// 点菜单按钮可能先清空选区、再执行 onPressed，若把空串也记进去，
  /// 「引用」就拿到空文本了。
  Widget _buildSelectionMenu(
    BuildContext context,
    SelectableRegionState state,
  ) {
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: selectionQuoteMenuItems(state.contextMenuButtonItems, () {
        final text = _selectedText.trim();
        state.hideToolbar();
        if (text.isEmpty) return;
        widget.state.quoteFrom(QuoteTarget.selection(text));
      }),
    );
  }

  /// 按 key 找元素再取 RenderBox（不用 GlobalKey，见 StickyCollapseWiring.bodyKey）。
  ///
  /// 遍历只发生在用户点「收起」时，不在滚动帧里，代价可忽略。
  RenderBox? _renderBoxByKey(Key key) {
    final root = _stackKey.currentContext as Element?;
    if (root == null) return null;
    Element? hit;
    void visit(Element e) {
      if (hit != null) return;
      if (e.widget.key == key) {
        hit = e;
        return;
      }
      e.visitChildElements(visit);
    }

    visit(root);
    final box = hit?.renderObject as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return null;
    return box;
  }

  /// 收起粘性块：折叠后补偿滚动位置，视线不跳。
  void _collapseSticky() {
    final state = widget.state;
    final entry = state.trackedEntry;
    if (entry == null) return;
    // 被折叠掉、且位于视口顶以上的高度 = 折叠后要把滚动位置补回去的量。
    var delta = 0.0;
    final stackBox = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    final bodyBox = _renderBoxByKey(entry.bodyKey);
    if (stackBox != null && bodyBox != null && bodyBox.hasSize) {
      final top = bodyBox.localToGlobal(Offset.zero, ancestor: stackBox).dy;
      final h = bodyBox.size.height;
      delta = (-top).clamp(0.0, h);
    }
    entry.onCollapse();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (delta <= 0) return;
      final pos = _scroll.position;
      final target = (pos.pixels + delta).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      _scroll.jumpTo(target);
    });
  }

  /// 点粘性条标题：回到该块的展开处。
  void _jumpToSticky() {
    final state = widget.state;
    final entry = state.trackedEntry;
    if (entry == null) return;
    final ctx = entry.headerContext();
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.0,
      duration: const Duration(milliseconds: 200),
    );
  }

  bool _onScrollNotification(ScrollNotification n) {
    // 只有 DragScrollActivity 发出的通知带 dragDetails（程序滚动为 null）。
    if (isUserScrollGesture(n)) {
      _wantsBottom = false;
    }
    if (n is ScrollStartNotification ||
        n is ScrollUpdateNotification ||
        n is ScrollEndNotification) {
      if (!_scrolling) {
        _scrolling = true;
        _extentAtScrollStart = _scroll.hasClients
            ? _scroll.position.maxScrollExtent
            : 0;
        _markListDirty();
      }
      _restartSettleTimer();
    }
    return false;
  }

  /// 列表状态变更要走帧末刷新。
  ///
  /// `ScrollStartNotification` 不一定来自手势：内容尺寸一变，
  /// `ScrollPosition.applyNewDimensions` 也会 `beginActivity` 派发一次，
  /// 而那时正处在**布局阶段**——此时直接 `setState` 会撞
  /// 「Build scheduled during frame」（debug 断言；release 下只会白白多排一帧）。
  /// 2026-12-12 展开思考全文 + 流式追加时真机复现，修法与上游 asulada/dsh-Chat
  /// `496c202` 一致。
  void _markListDirty() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      return;
    }
    setState(() {});
  }

  void _restartSettleTimer() {
    _settleTimer?.cancel();
    _settleTimer = Timer(DsMotion.freezeSettle, () {
      if (!mounted) return;
      setState(() {
        _scrolling = false;
      });
      // 解冻后若仍想贴底且内容在滚动期间长高了，补一次滚底；内容没变就不动，
      // 那是输入框把光标滚进视野一类的自滚，拽回去会让正文一沉一浮。
      final extentNow = _scroll.hasClients
          ? _scroll.position.maxScrollExtent
          : 0.0;
      if (shouldRepinAfterSettle(
        wantsBottom: _wantsBottom,
        atBottom: _atBottom,
        extentWhenScrollStarted: _extentAtScrollStart,
        extentNow: extentNow,
      )) {
        _scrollToBottomDeferred(animated: false);
      }
    });
  }

  /// ChatState 每次 notifyListeners（流式 delta / 提交 / 会话切换）都到这里。
  void _onStateChanged() {
    final sid = widget.state.sessionId;
    if (sid != _sessionId) _resetForSession();
    // 用户自己刚发了消息：把「想贴底」重新点起来，并直接滚过去。
    // 不这样做的话，往上翻历史时发的消息会被「用户在看旧内容」的粘性意图拦住
    // （2026-12-04 真机反馈「发送后不会自动拉到正文最底部，还停在原来的地方」）。
    if (widget.state.sendEpoch != _seenSendEpoch) {
      _seenSendEpoch = widget.state.sendEpoch;
      _wantsBottom = true;
      _scrollToBottomDeferred(animated: true);
    }
    if (widget.state.revealEpoch != _seenRevealEpoch) {
      _seenRevealEpoch = widget.state.revealEpoch;
      final target = widget.state.revealTarget;
      if (target != null) {
        final key = '${target.fromUser ? 'u' : 'a'}${target.seq}';
        unawaited(_jumpToEntry(key));
      }
    }
    _followBottom();
    // 展开/收起会改块的高度与位置，粘性条的可见性要跟着重算。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _updateSticky();
    });
  }

  void _followBottom() {
    // 历史翻页 prepend（第二轮反馈 A）：点「加载更早消息」时用户意图是
    // 向上看旧内容，不是贴底——此时 _wantsBottom 多半仍为 true（还站在
    // 底部点的按钮），prepend 后 maxScrollExtent 暴涨会触发跳底，视觉上
    // 「新消息把旧历史冲没了」。跳过一次跟随。
    if (widget.state.historyPageJustLoaded) {
      widget.state.historyPageJustLoaded = false;
      return;
    }
    // 设置里关掉「新回复自动贴底」：流式正文不再拽视图；用户自己发消息
    // 走上面 sendEpoch 那条路（照旧滚到底）。
    if (!appSettings.autoFollow) return;
    final hasItems = widget.state.messages.isNotEmpty || widget.state.streaming;
    if (!shouldAutoFollow(
      wantsBottom: _wantsBottom,
      hasItems: hasItems,
      streaming: widget.state.streaming,
    )) {
      return;
    }
    _scrollToBottomDeferred(
      animated: shouldAnimateFollow(widget.state.streaming),
    );
  }

  void _scrollToBottomDeferred({required bool animated}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scrollToBottom(animated: animated);
    });
  }

  void _scrollToBottom({required bool animated}) {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final target = pos.maxScrollExtent;
    if (target - pos.pixels <= kAtBottomTolerance) return;
    if (animated) {
      _scroll.animateTo(
        target,
        duration: DsMotion.scrollSettle,
        curve: Curves.easeOut,
      );
    } else {
      _scroll.jumpTo(target);
    }
  }

  // ---- 行派生与缓存 ----

  /// 重算行序列（输入指纹没变就不重算）。
  void _deriveRows(ChatState state) {
    final input = ChatRowsInput(
      messages: state.messages,
      folded: appSettings.foldedReplies,
      streaming: state.streaming,
      // history-v1 缺失时「加载更早消息」不出现：点下去只会 404，
      // 首屏历史本身已由老桥按旧口径返回。
      hasMoreHistory:
          state.historyHasMore &&
          CapabilityGate.enabled(state.gateway, DsCapabilities.history),
      historyTruncated: state.historyTruncated,
      streamingProcess: state.streamingProcess,
      streamReasoning: state.streamReasoning,
      maxTokensNotice: state.maxTokensNotice,
      linkError: state.lastError,
      // B：仅 bridge 明确 retryable 的错误给动作；429 已由 reportError 转成
      // 等待提示，不会挂可点的「重试」。
      errorRetry: state.lastErrorRetryable ? state.lastErrorRetry : null,
    );
    final signature = input.signature;
    if (signature == _rowsSignature) return;
    _rowsSignature = signature;

    final previousKeys = _previousKeys;
    final rows = deriveRows(input);
    _rows = rows;
    _index = {for (var i = 0; i < rows.length; i++) rows[i].key: i};
    if (_index.length != rows.length) {
      // 不变量：行 key 唯一（`deriveRows` 已去重）。撞了会让两行共用同一个
      // 元素身份，后果见 `deriveRows` 的注释。
      DshLog.w('rows: key 不唯一 index=${_index.length} rows=${rows.length}');
    }
    _previousKeys = {for (final row in rows) row.key};

    // 前插更早历史：老行的 delegate 下标不变，可见内容不跳位
    // （见文件头的不变量说明），所以这里不需要额外的锚点校正。
    // 但缓存要清：行数组下标变了，缓存里的控件是按行对象记的。
    final previousMessages = _previousMessages;
    _previousMessages = state.messages;
    final prepended = didPrependHistory(previousMessages, state.messages);
    if (prepended) {
      _built.clear();
    } else {
      // 行序列变了：只清掉已经不存在的行。
      _built.removeWhere((key, _) => !_index.containsKey(key));
    }
    // 新行集合：用来播入场动画。
    _freshKeys = {
      for (final row in rows)
        if (!previousKeys.contains(row.key)) row.key,
    };
  }

  /// 本批新出现的主键（新行播入场动画）。
  Set<String> _freshKeys = const {};

  /// 取一行的控件。
  ///
  /// 缓存整行（含行框与间距），见 [_buildRow]：行内容来自行自身的
  /// 才进缓存（ChatRow.cacheable），流式正文每次重建。
  Widget _rowWidget(ChatRow row, ChatState state) {
    return chatRowView(
      row,
      state: state,
      colors: widget.colors,
      onToggleTurn: (turn) => widget.onToggleTurn?.call(turn),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final colors = widget.colors;
    _deriveRows(state);
    // 目录快照每帧推给面板（帧后生效，面板订阅它做就地刷新）。
    _publishDirectory(_directoryEntries());

    final showFab = shouldShowFab(atBottom: _atBottom, scrolling: _scrolling);

    return LayoutBuilder(
      builder: (context, constraints) {
        _viewport = constraints.maxHeight;
        // 正文列宽按这一块**实际拿到的宽度**算（§4.16）：抽屉打开时页面被
        // 缩窄，列宽跟着收；用 MediaQuery 的整窗宽会算出比页面还宽的列。
        final columnMax = readableColumnWidth(constraints.maxWidth);
        // 零滚动线落在视口底部往上「输入条占高」的位置。
        // anchor = (视口高 - 底部留白) / 视口高；底部留白 = 渐隐带 + 输入条。
        final bottomPad = DsSpacing.chatListOverlap + DsSpacing.chatVeilFeather;
        final anchor = _viewport <= 0
            ? 1.0
            : ((_viewport - bottomPad) / _viewport).clamp(0.0, 1.0);

        return KeyedSubtree(
          key: _stackKey,
          child: Stack(
            children: [
              NotificationListener<ScrollNotification>(
                onNotification: _onScrollNotification,
                // SelectionArea（第二轮反馈 E）：长按可选字复制，assistant 的
                // gpt_markdown 内部 SelectableAdapter 注册到最近的 SelectionContainer。
                child: SelectionArea(
                  contextMenuBuilder: _buildSelectionMenu,
                  onSelectionChanged: (content) {
                    final text = content?.plainText ?? '';
                    if (text.isNotEmpty) _selectedText = text;
                  },
                  child: CustomScrollView(
                    controller: _scroll,
                    center: _centerKey,
                    anchor: anchor,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.manual,
                    slivers: [
                      // 顶部呼吸空间：正文与顶栏下沿留一点空
                      // （dsh-go 的 topInset + AppSpace.sm；这里顶栏已吃安全区，
                      // 只留间距本身）。
                      const SliverToBoxAdapter(
                        child: SizedBox(height: DsSpacing.chatListTopGap),
                      ),
                      // before 段：反向生长。delegate 下标 i → rows[split-1-i]。
                      SliverList(
                        key: _beforeKey,
                        delegate: SliverChildBuilderDelegate(
                          (context, i) =>
                              _buildRow(_split - 1 - i, state, columnMax),
                          childCount: _split,
                        ),
                      ),
                      // center 段：正向生长，从零滚动线往下长。
                      SliverList(
                        key: _centerKey,
                        delegate: SliverChildBuilderDelegate(
                          (context, i) =>
                              _buildRow(_split + i, state, columnMax),
                          childCount: _rows.length - _split,
                        ),
                      ),
                      // 尾部留白：滚到底时最后一条消息停在渐隐带之上，不贴着
                      // 输入条上沿被吃掉一截（dsh-go 的
                      // `SliverToBoxAdapter(SizedBox(height: bottomPad))`；
                      // 与 anchor 用同一个数，两处几何就自洽）。
                      SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
                    ],
                  ),
                ),
              ),
              // 右侧把手：点一下弹「正文目录」（按轮次列出、点一条跳过去）。
              // 2026-12-02 用户反馈「右侧完全没有提示」——原来只有一条透明的
              // 命中区，等于没有入口；现在挂一颗看得见的小胶囊，命中区覆盖
              // 整条右缘（translucent 让拖动照旧落到下层滚动视图）。
              if (_rows.length > 1)
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: DsSpacing.chatDirectoryStripWidth,
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _openDirectory,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: ChatDirectoryHandle(colors: colors),
                    ),
                  ),
                ),
              // 顶部粘性收起条：被跟踪块的标题行滑出视口顶后接管「收起」。
              ListenableBuilder(
                listenable: state,
                builder: (context, _) {
                  final entry = state.trackedEntry;
                  if (!state.stickyVisible || entry == null) {
                    return const SizedBox.shrink();
                  }
                  return Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: StickyCollapseBar(
                      colors: colors,
                      title: entry.title,
                      onCollapse: _collapseSticky,
                      onTapTitle: _jumpToSticky,
                    ),
                  );
                },
              ),
              // 跳转最新 FAB：!atBottom && !scrolling 时渐显，点击只滚到底。
              Positioned(
                right: DsSpacing.fabMargin,
                bottom: DsSpacing.fabMargin,
                child: IgnorePointer(
                  ignoring: !showFab,
                  child: AnimatedOpacity(
                    opacity: showFab ? DsMotion.fabOpacity : 0.0,
                    duration: DsMotion.fabFade,
                    child: _JumpToLatestFab(
                      colors: colors,
                      onTap: () => _scrollToBottom(animated: true),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// before 段与 center 段的分界（行数组下标）。
  ///
  /// 分界选「最后一条稳定行」：用户消息、助手正文、轮尾行——
  /// 这些行以后不会被合并或替换，可以放心当锚点。
  /// 找不到就分界 0（全部在 center 段）。
  int get _split {
    for (var i = _rows.length - 1; i >= 0; i--) {
      if (_rows[i].stable) return i + 1;
    }
    return 0;
  }

  // ---- 正文目录（按轮次列出、点一条跳过去）----

  /// 目录条目（按行序列指纹缓存）。
  List<ChatDirectoryEntry> _directoryEntries() {
    final signature = '$_rowsSignature|${_scannedTurns.length}';
    if (_dirSignature != signature) {
      _dirSignature = signature;
      final loaded = chatDirectoryEntries(_rows);
      _dirEntries = _scannedTurns.isEmpty
          ? loaded
          : mergeDirectoryEntries(loaded, _scannedTurns);
    }
    return _dirEntries;
  }

  /// 打开正文目录，点某条就跳过去。
  ///
  /// 面板订阅 [_dirFeed]：点「加载更早的消息」就地翻页、条目自己长出来，
  /// 不再关掉重开。
  Future<void> _openDirectory() async {
    if (_directoryEntries().isEmpty) return;
    _publishDirectory(_directoryEntries());
    final picked = await showChatDirectory(
      context,
      colors: widget.colors,
      feed: _dirFeed,
      onScan: _scanAllTurns,
    );
    if (picked == null || !mounted) return;
    await _jumpToEntry(picked);
  }

  /// 向服务端把这一会话的全部提问读一遍（目录顶部「读取全部轮次」）。
  ///
  /// 只读：不往正文里塞消息，点某一轮时才由 [_jumpToEntry] 按需翻页。
  Future<void> _scanAllTurns() async {
    final state = widget.state;
    final id = state.sessionId;
    if (id == null || id.isEmpty || _scanning) return;
    final before = _oldestSeq(state);
    if (before == null) return;
    setState(() => _scanning = true);
    _publishDirectory(_dirEntries);
    try {
      final turns = await _scanTurns(state, id, before);
      if (!mounted || state.sessionId != id) return;
      _scannedTurns = turns;
    } catch (_) {
      // 读失败就保持「只列已加载的那几轮」：目录是辅助入口，不该把整页拖崩。
    } finally {
      if (mounted && state.sessionId == id) {
        setState(() => _scanning = false);
        _publishDirectory(_directoryEntries());
      }
    }
  }

  /// 扫这一会话更早的提问：优先窄口帧，被拒就退回逐页 history。
  ///
  /// `history-questions`（能力位 `history-questions-v1`）由服务端自己翻页、
  /// 只回每轮那句提问，比逐页拉全文便宜一个量级；只有老桥**在帧上回
  /// `UNKNOWN_TYPE` / `NOT_IMPLEMENTED`** 时才回到逐页那条路（客户端先帧、
  /// 后回落，且回落原因要说得清）。
  Future<List<ChatDirectoryEntry>> _scanTurns(
    ChatState state,
    String id,
    int before,
  ) async {
    final gateway = state.gateway;
    if (gateway.hasFrame(historyQuestionsFrame)) {
      try {
        return await scanSessionQuestions(
          fetch: (cursor) => gateway.historyQuestions(id, beforeSeq: cursor),
          beforeSeq: before,
        );
      } on RequestException catch (e) {
        if (e.code != 'UNKNOWN_TYPE' && e.code != 'NOT_IMPLEMENTED') rethrow;
      }
    }
    return scanSessionTurns(
      // compact:true：超长字符串被桥压成「首 512 + …truncated… + 尾 512」，
      // 一整段历史的字节数能小一个量级；目录只要提问前几十个字，摘要够用。
      fetch: (cursor) => gateway.history(
        id,
        maxMessages: 200,
        beforeSeq: cursor,
        compact: true,
      ),
      beforeSeq: before,
    );
  }

  /// 已加载消息里最老的 seq（扫描起点）。
  int? _oldestSeq(ChatState state) {
    int? oldest;
    for (final m in state.messages) {
      final seq = m.seq;
      if (seq < 0) continue;
      if (oldest == null || seq < oldest) oldest = seq;
    }
    return oldest;
  }

  /// 跳到目录点中的那一轮：目标行还没进正文时先往前翻页，翻到了再跳。
  Future<void> _jumpToEntry(String key) async {
    var round = 0;
    while (!_index.containsKey(key) &&
        widget.state.historyHasMore &&
        round++ < 12) {
      await widget.state.loadOlder();
      if (!mounted) return;
    }
    await _jumpToRow(key);
  }

  /// 把目录快照推给面板。
  ///
  /// 必须帧后再推：build 期间给 ValueNotifier 赋值会同步通知监听者，
  /// 面板就得在自己的 build 里 markNeedsBuild —— Flutter 不允许。
  void _publishDirectory(List<ChatDirectoryEntry> entries) {
    final state = widget.state;
    final view = ChatDirectoryView(
      entries: entries,
      hasOlder: state.historyHasMore,
      loading: state.loadingOlder,
      scanning: _scanning,
      full: _scannedTurns.isNotEmpty,
    );
    final old = _dirFeed.value;
    if (identical(old.entries, view.entries) &&
        old.hasOlder == view.hasOlder &&
        old.loading == view.loading &&
        old.scanning == view.scanning &&
        old.full == view.full) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _dirFeed.value = view;
    });
  }

  /// 滚到主键为 [key] 的那一行，把它的上沿对到正文区上沿。
  ///
  /// 懒加载列表里一次算不准：跳过去之后上方的行才陆续构建，内容高度一变，
  /// 目标又被推走。所以改成伺服 —— 每帧量目标行与视口的全局坐标差、差多少
  /// 补多少，行一挂上树就必然收敛（最多十轮）。
  Future<void> _jumpToRow(String key) async {
    final start = _index[key];
    if (start == null || !_scroll.hasClients) return;
    // 用户主动跳到历史，就别再被新内容拽回底部。
    _wantsBottom = false;

    _scroll.position.jumpTo(
      _estimateOffsetFor(start).clamp(
        _scroll.position.minScrollExtent,
        _scroll.position.maxScrollExtent,
      ),
    );

    for (var round = 0; round < 10; round++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scroll.hasClients) return;
      final pos = _scroll.position;
      final row = _index[key];
      if (row == null) return; // 这一行没了（会话被清空/被折叠）

      final box = _mountedRows()[key]?.findRenderObject();
      if (box is RenderBox && box.attached) {
        // 目标行上沿离视口上沿还有多远：正数 = 在下方（要往下滚），负数反之。
        final viewport = RenderAbstractViewport.of(box);
        final gap = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
        if (gap.abs() < 1) return;
        pos.jumpTo(
          (pos.pixels + gap).clamp(pos.minScrollExtent, pos.maxScrollExtent),
        );
        continue;
      }

      // 正在前插更早的历史：这一帧别按估值外推（行缓存刚清空、目标行的
      // box 可能暂时为空），等它落定再量。
      if (widget.state.loadingOlder) continue;

      // 目标行这一帧还没构建：拿最近的已构建行 + 平均行高外推一段。
      final live = _mountedRows();
      final nearest = _nearestBuiltIndex(row, mounted: live);
      if (nearest == null) return;
      final nearBox = live[_rows[nearest].key]?.findRenderObject();
      if (nearBox is! RenderBox || !nearBox.attached) return;
      final nearOffset = RenderAbstractViewport.of(nearBox)
          .getOffsetToReveal(nearBox, 0.0)
          .offset;
      final step = nearOffset + (row - nearest) * _averageRowExtent();
      pos.jumpTo(step.clamp(pos.minScrollExtent, pos.maxScrollExtent));
    }
  }

  /// 按行号在两极之间线性插值：0 → 最旧（`minScrollExtent`，负方向），
  /// 末行 → 最新（`maxScrollExtent`）。只是估值，用来把目标行滚进构建范围。
  double _estimateOffsetFor(int index) => estimateRowOffset(
    index: index,
    rowCount: _rows.length,
    minExtent: _scroll.position.minScrollExtent,
    maxExtent: _scroll.position.maxScrollExtent,
  );

  /// 离 [index] 最近、且这一帧挂在树上的行下标。
  int? _nearestBuiltIndex(int index, {Map<String, BuildContext>? mounted}) {
    int? best;
    var bestGap = 1 << 30;
    for (final key in (mounted ?? _mountedRows()).keys) {
      final i = _index[key];
      if (i == null) continue;
      final gap = (i - index).abs();
      if (gap < bestGap) {
        bestGap = gap;
        best = i;
      }
    }
    return best;
  }

  /// 平均行高（整段可滚区域 / 行数），只当外推步长用。
  double _averageRowExtent() {
    if (_rows.isEmpty) return 0;
    final pos = _scroll.position;
    final total = pos.maxScrollExtent - pos.minScrollExtent;
    if (total <= 0) return 0;
    return total / _rows.length;
  }

  Widget _buildRow(int index, ChatState state, double columnMax) {
    if (index < 0 || index >= _rows.length) return const SizedBox.shrink();
    final row = _rows[index];
    final previous = index > 0 ? _rows[index - 1] : null;
    final gap = chatRowGapBefore(row, previous);
    final fresh = _freshKeys.contains(row.key);
    if (fresh) _freshKeys = {..._freshKeys}..remove(row.key);

    // 行内容来自行自身的才进缓存；间距变了也要重建（间距在行框上）。
    if (row.cacheable) {
      final cached = _built[row.key];
      if (cached != null &&
          identical(cached.row, row) &&
          cached.gap == gap &&
          cached.columnMax == columnMax &&
          !fresh) {
        return cached.widget;
      }
    }

    final body = _rowWidget(row, state);
    // 正文可读列（§4.16）：≤720 用满，更宽按 0.9 缩放；居中对齐。
    final keyed = KeyedSubtree(
      key: ValueKey<String>(row.key),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: columnMax),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              DsSpacing.screenPad,
              gap,
              DsSpacing.screenPad,
              0,
            ),
            child: fresh ? RowFadeIn(child: body) : body,
          ),
        ),
      ),
    );
    if (row.cacheable && !fresh) {
      _built[row.key] = (
        row: row,
        gap: gap,
        columnMax: columnMax,
        widget: keyed,
      );
    }
    return keyed;
  }
}

/// 跳转最新 FAB（对照 companion ChatDetail.kt:691-717）。
class _JumpToLatestFab extends StatelessWidget {
  const _JumpToLatestFab({required this.colors, required this.onTap});

  final DsColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: L10n.tr('chatui.s89'),
      child: InkResponse(
        onTap: onTap,
        radius: DsSpacing.fabSize / 2,
        child: Container(
          width: DsSpacing.fabSize,
          height: DsSpacing.fabSize,
          decoration: BoxDecoration(
            color: colors.bgLayer2,
            borderRadius: BorderRadius.circular(DsSpacing.fabSize / 2),
            border: Border.all(color: colors.borderL2),
          ),
          child: Icon(
            Icons.keyboard_arrow_down,
            size: DsSpacing.fabIconSize,
            color: colors.brand,
          ),
        ),
      ),
    );
  }
}
