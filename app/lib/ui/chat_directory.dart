/// 正文目录（2026-12-01 用户要求）：点正文右侧边条，弹出按轮次列出的目录，
/// 点一条直接滚到那一条。
///
/// 只列「用户提问」——一轮的起点。助手正文、过程组、轮尾行都跟着这一轮走，
/// 全列出来会把面板变成消息流水账，反而更不好找。
library;

import 'package:material_ui/material_ui.dart';

import '../design/l10n.dart';
import '../bridge/models.dart';
import '../design/tokens.dart';
import 'chat_rows.dart';
import 'window_class.dart';

/// 目录面板订阅的一份快照：行序列一变，`ChatList` 推新值，面板原地刷新。
class ChatDirectoryView {
  const ChatDirectoryView({
    required this.entries,
    required this.hasOlder,
    this.loading = false,
    this.scanning = false,
    this.full = false,
  });

  final List<ChatDirectoryEntry> entries;

  /// 服务端还有更早的历史。
  final bool hasOlder;

  /// 正在翻页（`ChatState.loadingOlder`）。
  final bool loading;

  /// 目录顶部那一行跑着的时候：正在向服务端读全部轮次。
  final bool scanning;

  /// 服务端全部轮次已经读完：不再显示「读取全部轮次」那一行。
  final bool full;
}

/// 目录里的一条：一轮提问在行序列里的位置。
class ChatDirectoryEntry {
  const ChatDirectoryEntry({
    required this.rowKey,
    required this.rowIndex,
    required this.turn,
    required this.preview,
    this.at,
    this.seq = -1,
  });

  /// 该轮首行在行序列里的下标（跳转锚点，见 `ChatList` 里的行跳转）。
  final int rowIndex;

  /// 该行的稳定主键（`ChatRow.key`）：目录面板开着的时候行序列可能变（流式
  /// 追加、整轮折起），按下标跳会指到别的行上去，所以跳转认这个。
  final String rowKey;

  /// 第几轮，从 1 起。
  final int turn;

  /// 提问的摘要（空白已折叠、超长截断）。
  final String preview;

  /// 提问时间（epoch ms）；流式中的临时消息没有时间，为 null。
  final int? at;

  /// 该轮提问在服务端的事件序号：≥0 = 服务端记录，-1 = 本地回执（未提交）。
  final int seq;

  /// 这条有服务端的事件序号（目录里据此标「服务端 / 本地」）。
  bool get fromServer => seq >= 0;
}

/// 从行序列抽目录条目（纯函数，便于单测）。
///
/// 只认 [UserRow]：它是一轮的唯一稳定起点，其余行都由它派生。
List<ChatDirectoryEntry> chatDirectoryEntries(List<ChatRow> rows) {
  final out = <ChatDirectoryEntry>[];
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    if (row is! UserRow) continue;
    out.add(
      ChatDirectoryEntry(
        rowIndex: i,
        rowKey: row.key,
        turn: out.length + 1,
        preview: chatDirectoryPreview(row.message),
        at: row.message.startedAt,
        seq: row.message.seq,
      ),
    );
  }
  return out;
}

/// 一条消息在目录里的摘要：有正文取首段，只有图时写图数。
String chatDirectoryPreview(ChatMessage message, {int max = 42}) =>
    chatDirectorySummary(
      text: message.text,
      images: message.images.length,
      max: max,
    );

/// 摘要规则的唯一实现：空白折叠成单空格、只有图写「［图片 ×N］」、
/// 全空写「（空消息）」、超过 [max] 字截断加省略号。
///
/// 抽出来的原因是目录有两个来源：正文里已加载的行（有 [ChatMessage]）与
/// `history-questions` 帧扫回来的提问（只有 text + 图数）。规则留一处，
/// 两条路的摘要才不会长得不一样。
String chatDirectorySummary({
  required String text,
  int images = 0,
  int max = 42,
}) {
  final collapsed = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.isEmpty) {
    return images > 0
        ? L10n.tr('chatui.s8', {'count': images})
        : L10n.tr('chatui.s9');
  }
  return collapsed.length <= max
      ? collapsed
      : '${collapsed.substring(0, max)}…';
}

/// 目录里的时间：当天只写时:分，跨天补上月-日。
String chatDirectoryClock(int? epochMs, {DateTime? now}) {
  if (epochMs == null) return '';
  final at = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final ref = now ?? DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final clock = '${two(at.hour)}:${two(at.minute)}';
  final sameDay =
      at.year == ref.year && at.month == ref.month && at.day == ref.day;
  return sameDay ? clock : '${two(at.month)}-${two(at.day)} $clock';
}

/// 打开正文目录。返回被点中那条的行主键，取消为 null。
///
/// 面板是**活的**：订阅 [feed]，`loadOlder()` 之后行序列一变就原地刷新，
/// 不再关掉重开（2026-12-02 用户问「为什么要多这一步」之后改的）。
Future<String?> showChatDirectory(
  BuildContext context, {
  required DsColors colors,
  required ValueNotifier<ChatDirectoryView> feed,
  required Future<void> Function() onScan,
}) {
  return showModalBottomSheet<String>(
    context: context,
    constraints: modalSheetConstraints(context),
    backgroundColor: colors.bgLayer1,
    isScrollControlled: true,
    builder: (_) =>
        ChatDirectorySheet(colors: colors, feed: feed, onScan: onScan),
  );
}

/// 目录面板本体：标题行 + 可滚的轮次列表（订阅 feed 原地刷新）。
class ChatDirectorySheet extends StatefulWidget {
  const ChatDirectorySheet({
    super.key,
    required this.colors,
    required this.feed,
    required this.onScan,
  });

  final DsColors colors;
  final ValueNotifier<ChatDirectoryView> feed;

  /// 点「读取全部轮次」时调：向服务端把这一会话的全部提问读一遍。
  final Future<void> Function() onScan;

  @override
  State<ChatDirectorySheet> createState() => _ChatDirectorySheetState();
}

class _ChatDirectorySheetState extends State<ChatDirectorySheet> {
  final ScrollController _scroll = ScrollController();

  /// 上一次看到的条目数：新条目插在最前面，靠它认出「刚加载了一页」。
  int _count = 0;

  @override
  void initState() {
    super.initState();
    _count = widget.feed.value.entries.length;
    widget.feed.addListener(_onFeed);
  }

  @override
  void dispose() {
    widget.feed.removeListener(_onFeed);
    _scroll.dispose();
    super.dispose();
  }

  void _onFeed() {
    final count = widget.feed.value.entries.length;
    final grew = count > _count;
    _count = count;
    if (!grew) return;
    // 新的一页插在列表最前面：滚回顶部，让刚加载的更早那几轮直接露出来。
    // 必须等这一帧布局完——否则 minScrollExtent 还是旧列表的。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.minScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    // 高度取屏幕的 0.62：够看七八轮，又不至于把正文全盖住——
    // 关掉面板后还能看见刚才那条消息落在哪儿。
    final height = MediaQuery.sizeOf(context).height * 0.62;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: height,
        child: ValueListenableBuilder<ChatDirectoryView>(
          valueListenable: widget.feed,
          builder: (context, view, _) {
            final entries = view.entries;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    DsSpacing.screenPad,
                    DsSpacing.blockGap,
                    DsSpacing.screenPad,
                    DsSpacing.composerKeyGap,
                  ),
                  child: Row(
                    children: [
                      Text(
                        L10n.tr('chatui.s10'),
                        style: DsTypography.h4.copyWith(color: c.labelPrimary),
                      ),
                      const Spacer(),
                      Text(
                        view.full
                            ? L10n.tr('chatui.s11', {'count': entries.length})
                            : L10n.tr('chatui.s12', {'count': entries.length}),
                        style: DsTypography.caption.copyWith(
                          color: c.labelTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(
                      DsSpacing.screenPad,
                      0,
                      DsSpacing.screenPad,
                      DsSpacing.screenPad,
                    ),
                    itemCount:
                        entries.length + (view.hasOlder && !view.full ? 1 : 0),
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: DsSpacing.composerKeyGap),
                    itemBuilder: (context, i) {
                      final head = view.hasOlder && !view.full;
                      if (head && i == 0) {
                        return _DirectoryScanTile(
                          colors: c,
                          scanning: view.scanning,
                          onTap: widget.onScan,
                        );
                      }
                      final entry = entries[head ? i - 1 : i];
                      return _DirectoryTile(
                        key: ValueKey<String>(entry.rowKey),
                        entry: entry,
                        colors: c,
                        onTap: () => Navigator.of(context).pop(entry.rowKey),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 目录里的一行：轮次序号 + 提问摘要 + 时间。
class _DirectoryTile extends StatelessWidget {
  const _DirectoryTile({
    super.key,
    required this.entry,
    required this.colors,
    required this.onTap,
  });

  final ChatDirectoryEntry entry;
  final DsColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final clock = chatDirectoryClock(entry.at);
    return Material(
      color: c.bgOverlay,
      borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            DsSpacing.composerKeyGap,
            DsSpacing.composerKeyGap,
            DsSpacing.composerKeyGap,
            DsSpacing.composerKeyGap,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: DsSpacing.chatDirectoryTurnWidth,
                child: Text(
                  '${entry.turn}',
                  textAlign: TextAlign.center,
                  style: DsTypography.smallStrong.copyWith(
                    color: c.labelTertiary,
                  ),
                ),
              ),
              const SizedBox(width: DsSpacing.composerKeyGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.preview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: DsTypography.small.copyWith(color: c.labelPrimary),
                    ),
                    if (clock.isNotEmpty)
                      Text(
                        clock,
                        style: DsTypography.caption.copyWith(
                          color: c.labelTertiary,
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: DsSpacing.chipIconGap),
                child: Text(
                  entry.fromServer
                      ? L10n.tr('chatui.s13')
                      : L10n.tr('chatui.s14'),
                  style: DsTypography.caption.copyWith(color: c.labelTertiary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 目录顶部那条「读取全部轮次」：点它把服务端的历史整段扫一遍，目录从此覆盖
/// 全部提问，而不是只有已经加载进正文的那一页。
///
/// 2026-12-02 用户反馈：目录只列已加载窗口，等于「更早的轮次根本看不见」。
/// 扫描只读、不动正文列表；点某一轮时再按需把那一段翻进列表。
class _DirectoryScanTile extends StatelessWidget {
  const _DirectoryScanTile({
    required this.colors,
    required this.scanning,
    required this.onTap,
  });

  final DsColors colors;
  final bool scanning;
  final Future<void> Function() onTap;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Material(
      color: c.bgOverlay,
      borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: scanning ? null : () => onTap(),
        child: Padding(
          padding: const EdgeInsets.all(DsSpacing.composerKeyGap),
          child: Row(
            children: [
              if (scanning)
                SizedBox(
                  width: DsSpacing.chipIconSize,
                  height: DsSpacing.chipIconSize,
                  child: CircularProgressIndicator(
                    strokeWidth: DsSpacing.chatDirectoryProgressStroke,
                    color: c.labelTertiary,
                  ),
                )
              else
                Icon(
                  Icons.history,
                  size: DsSpacing.chipIconSize,
                  color: c.labelTertiary,
                ),
              const SizedBox(width: DsSpacing.composerKeyGap),
              Text(
                scanning ? L10n.tr('chatui.s15') : L10n.tr('chatui.s16'),
                style: DsTypography.small.copyWith(color: c.labelTertiary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 右侧的目录把手：贴右缘的一颗窄胶囊。
///
/// 2026-12-02 用户反馈「右侧没有提示，完全不知道有这个功能」——边条本身只是
/// 一条透明的命中区，必须再给一个看得见的入口，否则等于没有。
class ChatDirectoryHandle extends StatelessWidget {
  const ChatDirectoryHandle({super.key, required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: L10n.tr('chatui.s10'),
      button: true,
      child: Container(
        width: DsSpacing.chatDirectoryStripWidth,
        height: DsSpacing.chatDirectoryHandleHeight,
        decoration: BoxDecoration(
          color: colors.bgOverlay,
          borderRadius: const BorderRadius.horizontal(
            left: Radius.circular(DsSpacing.chatDirectoryStripWidth),
          ),
          border: Border.all(color: colors.borderL1),
        ),
        child: Icon(
          Icons.format_list_bulleted,
          size: DsSpacing.chipIconSize,
          color: colors.labelTertiary,
        ),
      ),
    );
  }
}

/// 目录跳转的初始估值（纯函数）：按行号在 [minExtent]（最旧，负方向）与
/// [maxExtent]（最新）之间线性插值。
///
/// 注意这个列表用 `center` 锚定：历史落在负方向，正方向可滚的只有底部那一
/// 小段（`maxScrollExtent` 常常只有几十像素）。所以**不能**写成
/// `maxExtent * 行号比例` —— 那样任何一条都落在底部，也就是 2026-12-02
/// 用户反馈的「点哪条都跳到最后一条」。
double estimateRowOffset({
  required int index,
  required int rowCount,
  required double minExtent,
  required double maxExtent,
}) {
  final span = rowCount - 1;
  if (span <= 0) return maxExtent;
  final fromBottom = (span - index) / span;
  return maxExtent - (maxExtent - minExtent) * fromBottom;
}
