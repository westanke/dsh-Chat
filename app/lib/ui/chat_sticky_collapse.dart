// ---------- 顶部粘性收起条 ----------
//
// 展开块（工具过程组 / 思考全文）的收起按钮滑出视口后，钉在会话列表顶部：
// 正文继续可滑，用户随时能一键收起，不必再滑回展开处找那个小箭头。
//
// 规则（用户 2026-11-30 拍板）：
// - 同时只「跟踪」一个块：展开另一个块时旧块**解除锁定但保持展开**；
// - 点顶栏「收起」→ 收起该块，并由列表侧补偿滚动位置，视线不跳。
//
// 为什么单独一个 mixin 而不是塞进 GroupExpandState：钉住是「视口」层面的
// 临时态（滚动时随时变），GroupExpandState 管的是「内容」的持久展开态
// （跨历史 reload 稳定）。两者生命周期不同，分开住更清楚。

library;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../design/app_settings.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';

/// 粘性收起条的接线参数：把这个组件的标题行/展开体接到状态里。
class StickyCollapseWiring {
  const StickyCollapseWiring({
    required this.state,
    required this.blockKey,
    required this.onCollapse,
    required this.isExpanded,
  });

  final StickyCollapseState state;

  /// 块的稳定标识（同一块跨重建不变）。
  final String blockKey;

  /// 收起动作。
  final VoidCallback onCollapse;

  /// 块当前是否仍展开（收起后顶栏就该消失）。
  final bool Function() isExpanded;

  /// 包住标题行（滑出视口顶后顶栏接管）。
  Widget wrapHeader({required String title, required Widget child}) =>
      StickyHeader(
        state: state,
        blockKey: blockKey,
        title: title,
        onCollapse: onCollapse,
        isExpanded: isExpanded,
        child: child,
      );

  /// 展开体的定位键（量被折叠掉的高度，补偿滚动用）。
  ///
  /// **只用 `ValueKey`，绝不用 `GlobalKey`**：展开体在 sliver 子项里，行一旦跨段
  /// 搬迁，GlobalKey 会被框架当成「搬到别处」去 retake，旧 sliver 当帧没重建就报
  /// Duplicate GlobalKey / `_elements.contains(element)`，那一块直接画不出来
  /// （release 灰块、debug 红块，2026-12-12 报告 §12）。要量高度按 key 遍历元素树即可。
  Key get bodyKey => state.stickyBodyKey(blockKey);

  /// 展开这个块时登记为被跟踪块（同时只跟踪一个）。
  void track() => state.trackStickyBlock(blockKey);
}

/// 标题行在栈坐标里的位置采样结果。
class StickyAnchor {
  const StickyAnchor(this.top, this.height);

  /// 标题行顶边相对列表 Stack 的 y（负数 = 已在视口上沿之外）。
  final double top;

  /// 标题行高度。
  final double height;
}

/// 安全取 [context] 对应的 RenderBox；拿不到就返回 null，**绝不抛异常**。
///
/// 为什么不直接 `context.findRenderObject()`：调用点大多在帧回调里（滚动监听、
/// `ChatState` 通知后的 post-frame 重算粘性条）。列表容器可能刚好处于
/// 「已停用/构建失败」的状态——会话切换、空态↔列表互换、某一帧构建中途抛错后
/// 框架留下一棵 failed 子树——此时 `findRenderObject()` 在 debug 下直接抛
/// `Cannot get renderObject of inactive element.`，release 下则返回一个已 detach
/// 的 RenderBox。两种都得挡：
/// - `context.mounted == false`（已 unmount）；
/// - 元素停用但仍挂着（`mounted` 仍为 true，这个坑最容易漏）；
/// - 取到的 box 没挂在树上 / 还没 layout（`attached`、`hasSize`）。
///
/// 2026-12-13 真机红屏（`_elements.contains(element)` + 每帧刷
/// `Cannot get renderObject of inactive element`）就是这条链：异常从帧回调抛进
/// `SchedulerBinding._invokeFrameCallback`，每次 notify 再排一次回调，于是刷屏。
RenderBox? liveRenderBox(BuildContext? context) {
  if (context == null) return null;
  if (context is Element && !context.mounted) return null;
  final RenderObject? object;
  try {
    object = context.findRenderObject();
  } catch (_) {
    // inactive/failed 元素：debug 断言抛在这里，吞掉当作「没有容器」。
    return null;
  }
  if (object is! RenderBox) return null;
  if (!object.attached || !object.hasSize) return null;
  return object;
}

/// 一个已登记的可钉顶展开块。
class StickyBlockEntry {
  StickyBlockEntry({
    required this.title,
    required this.onCollapse,
    required this.isExpanded,
    required this.measureHeader,
    required this.headerContext,
    required this.bodyKey,
  });

  /// 顶栏标题（现值，重建时更新）。
  final String title;

  /// 收起动作。
  final VoidCallback onCollapse;

  /// 当前是否仍展开（收起后顶栏就该消失）。
  final bool Function() isExpanded;

  /// 标题行在栈坐标里的位置采样（判它是否滑出视口顶）。
  ///
  /// 用回调而不是 `GlobalKey`：标题行在 sliver 子项里，GlobalKey 跨段搬迁会被框架
  /// retake，旧 sliver 当帧没重建就报 `_elements.contains(element)`（同 2026-12-12
  /// 报告 §12 的灰块根因）。回调直接问 State 自己的 renderObject，零 GlobalKey。
  final StickyAnchor? Function(RenderBox? stackBox) measureHeader;

  /// 点顶栏标题要滚回去的那个点（State 自己产出，列表侧只做 `ensureVisible`）。
  final BuildContext? Function() headerContext;

  /// 展开体的定位键（`ValueKey`，量高度时按 key 遍历元素树找它）。
  final Key bodyKey;
}

/// 粘性收起条的状态宿主（挂在 ChatState 上）。
mixin StickyCollapseState on ChangeNotifier {
  final Map<String, StickyBlockEntry> _blocks = {};
  String? _trackedKey;
  bool _stickyVisible = false;

  /// 当前跟踪的块（没跟踪 / 已收起 / 未登记 → null）。
  StickyBlockEntry? get trackedEntry {
    final key = _trackedKey;
    if (key == null) return null;
    final entry = _blocks[key];
    if (entry == null || !entry.isExpanded()) return null;
    return entry;
  }

  /// 当前跟踪的块 key（列表侧补偿滚动时要用）。
  String? get stickyTrackedKey => _trackedKey;

  /// 顶栏是否该显示。
  bool get stickyVisible => _stickyVisible;

  /// 顶栏标题（没显示时为空）。
  String get stickyTitle {
    if (!_stickyVisible) return '';
    final entry = trackedEntry;
    return entry == null ? '' : entry.title;
  }

  /// 登记一个块（按 key 覆盖，天然幂等）。
  void registerStickyBlock(String key, StickyBlockEntry entry) {
    _blocks[key] = entry;
  }

  /// 标题行被回收：跟踪中的块保留登记（顶栏继续可用），其余直接清掉。
  void detachStickyHeader(String key) {
    if (_trackedKey == key) return;
    unregisterStickyBlock(key);
  }

  /// 注销一个块。
  ///
  /// 通知一律推到帧末：`StickyHeader.dispose()` 与 `didUpdateWidget` 都会走到
  /// 这里，那时树是**锁住**的，同步 `notifyListeners()` 会让监听方的
  /// `setState` 撞上「widget tree was locked」（debug 断言；2026-12-12 展开
  /// 思考全文后滑走、行被回收时复现）。修法与上游 asulada/dsh-Chat `496c202` 一致。
  void unregisterStickyBlock(String key) {
    _blocks.remove(key);
    if (_trackedKey != key) return;
    _trackedKey = null;
    _stickyVisible = false;
    SchedulerBinding.instance.addPostFrameCallback((_) => notifyListeners());
  }

  /// 跟踪某个块（同时只跟踪一个）。
  ///
  /// 展开另一个块时调用：旧的自动解除锁定，但**保持展开**（不自动收起）。
  void trackStickyBlock(String key) {
    if (!appSettings.stickyCollapseEnabled) return;
    if (_trackedKey == key) return;
    _trackedKey = key;
    notifyListeners();
  }

  /// 停止跟踪（块被收起 / 会话切换）。
  void untrackStickyBlock([String? key]) {
    if (key != null && _trackedKey != key) return;
    if (_trackedKey == null) return;
    _trackedKey = null;
    _stickyVisible = false;
    notifyListeners();
  }

  /// 清空粘性条全部状态（换会话 / 新建会话 / 关掉全局开关）。
  ///
  /// 根因：换会话只清了 messages/projections/streaming 等，sticky 的
  /// `_blocks`/`_trackedKey`/`_stickyVisible` 留在 ChatState 上——旧会话的
  /// entry 闭包指向已 dispose 的 widget，`isExpanded()` 仍返回 true，顶栏挂着
  /// 旧标题且点「收起」调到旧 widget（已失效），于是「换会话还在且关不掉」。
  ///
  /// 只清数据、不 notify：调用方（openSession/newChat 的 notifyListeners、
  /// appSettings 监听）会在同一次变更里通知；这里再通知会和帧内 setState 撞
  /// 「tree locked」（同 [unregisterStickyBlock] 的时序约束）。
  void clearStickyCollapse() {
    _blocks.clear();
    _trackedKey = null;
    _stickyVisible = false;
  }

  /// 顶栏可见性（由列表侧按标题行位置算）。
  void setStickyVisible(bool visible) {
    // 全局开关关掉时顶栏永不显示；同时挡住关闭后再被滚动回调点亮。
    final show = visible && appSettings.stickyCollapseEnabled;
    if (_stickyVisible == show) return;
    _stickyVisible = show;
    notifyListeners();
  }

  /// 展开体的定位键（值相等即可，不持有 GlobalKey —— 见 [StickyCollapseWiring.bodyKey] 的注释）。
  Key stickyBodyKey(String key) => ValueKey<String>('stickyBody:$key');
}

/// 展开块的标题行：包一层定位键 + 登记到状态里。
///
/// 标题滑出视口顶后，列表侧就把它顶到顶部当粘性收起条用。
class StickyHeader extends StatefulWidget {
  const StickyHeader({
    super.key,
    required this.state,
    required this.blockKey,
    required this.title,
    required this.onCollapse,
    required this.isExpanded,
    required this.child,
  });

  final StickyCollapseState state;
  final String blockKey;
  final String title;
  final VoidCallback onCollapse;

  /// 块当前是否展开（收起后顶栏消失）。
  final bool Function() isExpanded;
  final Widget child;

  @override
  State<StickyHeader> createState() => _StickyHeaderState();
}

class _StickyHeaderState extends State<StickyHeader> {
  /// 标题行在栈坐标里的位置（栈 = 列表那层 Stack 的 RenderBox）。
  StickyAnchor? _measureHeader(RenderBox? stackBox) {
    if (!mounted || stackBox == null || !stackBox.attached) return null;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return null;
    final top = box.localToGlobal(Offset.zero, ancestor: stackBox).dy;
    return StickyAnchor(top, box.size.height);
  }

  BuildContext? _headerContext() => mounted ? context : null;

  @override
  void initState() {
    super.initState();
    _register();
  }

  @override
  void didUpdateWidget(StickyHeader old) {
    super.didUpdateWidget(old);
    if (old.blockKey != widget.blockKey) {
      old.state.unregisterStickyBlock(old.blockKey);
    }
    _register();
  }

  @override
  void dispose() {
    widget.state.detachStickyHeader(widget.blockKey);
    super.dispose();
  }

  void _register() {
    widget.state.registerStickyBlock(
      widget.blockKey,
      StickyBlockEntry(
        title: widget.title,
        onCollapse: widget.onCollapse,
        isExpanded: widget.isExpanded,
        measureHeader: _measureHeader,
        headerContext: _headerContext,
        bodyKey: widget.state.stickyBodyKey(widget.blockKey),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 顶部粘性收起条：标题 + 「收起」。
///
/// 点标题回到该块的展开处（用户抱怨的「要滑回去才能收」的反向操作）；
/// 点「收起」收起它（列表侧再补偿滚动，视线不跳）。
class StickyCollapseBar extends StatelessWidget {
  const StickyCollapseBar({
    super.key,
    required this.colors,
    required this.title,
    required this.onCollapse,
    this.onTapTitle,
  });

  final DsColors colors;
  final String title;

  /// 收起当前块。
  final VoidCallback onCollapse;

  /// 点标题回到展开处（可空）。
  final VoidCallback? onTapTitle;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final label = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: DsTypography.small.copyWith(color: c.labelSecondary),
    );
    return Container(
      decoration: BoxDecoration(
        color: c.bgBase,
        border: Border(bottom: BorderSide(color: c.borderL1)),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.screenPad,
        vertical: DsSpacing.stickyBarPadV,
      ),
      child: Row(
        children: [
          if (onTapTitle != null)
            Expanded(
              child: InkWell(onTap: onTapTitle, child: label),
            )
          else
            Expanded(child: label),
          const SizedBox(width: DsSpacing.chipIconGap),
          InkWell(
            onTap: onCollapse,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpacing.stickyBarBtnPadH,
                vertical: DsSpacing.stickyBarBtnPadV,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.expand_less, size: 16, color: c.brand),
                  const SizedBox(width: DsSpacing.chipIconGap),
                  Text(
                    L10n.tr('chatui.s88'),
                    style: DsTypography.small.copyWith(color: c.brand),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
