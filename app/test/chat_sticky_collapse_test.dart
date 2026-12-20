// 顶部粘性收起条的测试（2026-11-30）。
//
// 需求：展开块（工具过程组 / 思考全文）内容多，用户下滑查看后想收缩，
// 但必须滑回展开处才点得到那个小箭头。现在收起按钮滑出视口顶后钉在顶部，
// 正文继续可滑。
//
// 规则（用户拍板）：
//   - 同时只跟踪一个块：展开新块时旧块解除锁定但保持展开；
//   - 点顶栏「收起」后由列表侧补偿滚动位置，视线不跳。

import 'package:dshchat/bridge/history_page.dart';
import 'package:dshchat/bridge/tool_call.dart';
import 'package:dshchat/design/app_settings.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_sticky_collapse.dart';
import 'package:dshchat/ui/process_group.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 最小状态宿主：只实现 mixin 需要的能力。
class _Host extends ChangeNotifier with StickyCollapseState {}

void main() {
  group('StickyCollapseState', () {
    test('未跟踪时没有可钉顶的块', () {
      final host = _Host();
      expect(host.trackedEntry, isNull);
      expect(host.stickyVisible, isFalse);
      expect(host.stickyTitle, '');
    });

    test('登记后可跟踪，顶栏标题随登记项', () {
      final host = _Host();
      var expanded = true;
      host.registerStickyBlock(
        'g1',
        StickyBlockEntry(
          title: '已执行 3 步',
          onCollapse: () => expanded = false,
          isExpanded: () => expanded,
          measureHeader: (_) => null,
        headerContext: () => null,
          bodyKey: const ValueKey<String>('b'),
        ),
      );
      expect(host.trackedEntry, isNull);

      host.trackStickyBlock('g1');
      expect(host.trackedEntry, isNotNull);
      expect(host.stickyTrackedKey, 'g1');

      host.setStickyVisible(true);
      expect(host.stickyVisible, isTrue);
      expect(host.stickyTitle, '已执行 3 步');
    });

    test('展开新块时旧块解除锁定但保持展开', () {
      final host = _Host();
      var aOpen = true;
      var bOpen = true;
      host.registerStickyBlock(
        'a',
        StickyBlockEntry(
          title: 'A',
          onCollapse: () => aOpen = false,
          isExpanded: () => aOpen,
          measureHeader: (_) => null,
        headerContext: () => null,
          bodyKey: const ValueKey<String>('b'),
        ),
      );
      host.registerStickyBlock(
        'b',
        StickyBlockEntry(
          title: 'B',
          onCollapse: () => bOpen = false,
          isExpanded: () => bOpen,
          measureHeader: (_) => null,
        headerContext: () => null,
          bodyKey: const ValueKey<String>('b'),
        ),
      );

      host.trackStickyBlock('a');
      host.trackStickyBlock('b');

      // 跟踪切到 b；a 只是解除锁定，没有被收起。
      expect(host.stickyTrackedKey, 'b');
      expect(aOpen, isTrue);
      expect(bOpen, isTrue);
    });

    test('块收起后不再可钉顶（顶栏消失）', () {
      final host = _Host();
      var open = true;
      host.registerStickyBlock(
        'g',
        StickyBlockEntry(
          title: 'T',
          onCollapse: () => open = false,
          isExpanded: () => open,
          measureHeader: (_) => null,
        headerContext: () => null,
          bodyKey: const ValueKey<String>('b'),
        ),
      );
      host.trackStickyBlock('g');
      host.setStickyVisible(true);
      expect(host.stickyVisible, isTrue);

      open = false;
      expect(host.trackedEntry, isNull);
    });

    test('注销被跟踪的块会清掉顶栏', () {
      final host = _Host();
      host.registerStickyBlock(
        'g',
        StickyBlockEntry(
          title: 'T',
          onCollapse: () {},
          isExpanded: () => true,
          measureHeader: (_) => null,
        headerContext: () => null,
          bodyKey: const ValueKey<String>('b'),
        ),
      );
      host.trackStickyBlock('g');
      host.setStickyVisible(true);

      host.unregisterStickyBlock('g');
      expect(host.trackedEntry, isNull);
      expect(host.stickyVisible, isFalse);
    });

    test('换会话清空后旧块不再残留（顶栏可关闭的根因回归）', () {
      // 真机 2026-12-20：换会话后粘性条挂着旧会话标题，点「收起」调到旧
      // widget 已失效 → 关不掉。根因是换会话只清 messages 没清 sticky 状态。
      final host = _Host();
      var staleOpen = true;
      host.registerStickyBlock(
        'old-session-block',
        StickyBlockEntry(
          title: '旧会话的展开块',
          onCollapse: () => staleOpen = false,
          isExpanded: () => staleOpen,
          measureHeader: (_) => null,
          headerContext: () => null,
          bodyKey: const ValueKey<String>('b'),
        ),
      );
      host.trackStickyBlock('old-session-block');
      host.setStickyVisible(true);
      expect(host.stickyTitle, '旧会话的展开块');

      // openSession/newChat 调 clearStickyCollapse：登记表/跟踪/可见态全清。
      host.clearStickyCollapse();
      expect(host.trackedEntry, isNull);
      expect(host.stickyTrackedKey, isNull);
      expect(host.stickyVisible, isFalse);
      expect(host.stickyTitle, '');

      // 旧块的 isExpanded 仍为 true（它没被收起），但已不在登记表里，
      // 顶栏不会被它点亮。
      expect(staleOpen, isTrue);
      host.setStickyVisible(true);
      expect(host.stickyVisible, isTrue); // 重新跟踪仍可显示（开关默认开）
    });

    test('全局开关关掉后不跟踪、不显示，重新打开可恢复', () {
      final host = _Host();
      final original = appSettings.stickyCollapseEnabled;
      addTearDown(() => appSettings.setStickyCollapseEnabled(original));

      host.registerStickyBlock(
        'g',
        StickyBlockEntry(
          title: 'T',
          onCollapse: () {},
          isExpanded: () => true,
          measureHeader: (_) => null,
          headerContext: () => null,
          bodyKey: const ValueKey<String>('b'),
        ),
      );

      appSettings.setStickyCollapseEnabled(false);
      // 关掉开关时状态宿主（ChatState.notifyUi）会调 clearStickyCollapse；
      // 这里直接调同一方法模拟，并验证 track/setVisible 都被挡住。
      host.clearStickyCollapse();
      host.trackStickyBlock('g');
      expect(host.stickyTrackedKey, isNull, reason: '关闭后不该开始跟踪');
      host.setStickyVisible(true);
      expect(host.stickyVisible, isFalse, reason: '关闭后顶栏不该显示');

      appSettings.setStickyCollapseEnabled(true);
      host.trackStickyBlock('g');
      host.setStickyVisible(true);
      expect(host.stickyTrackedKey, 'g');
      expect(host.stickyVisible, isTrue, reason: '重新打开后恢复');
    });

    test('展开体的定位键按 key 值相等，且不再是 GlobalKey', () {
      // GlobalKey 在 sliver 子项里会被框架 retake（灰块根因，报告 §12）；
      // 现在只留 ValueKey，量高度靠遍历元素树。
      final host = _Host();
      final k1 = host.stickyBodyKey('g');
      final k2 = host.stickyBodyKey('g');
      expect(k1, isA<ValueKey<String>>());
      expect(k1, isNot(isA<GlobalKey>()));
      expect(k1, k2, reason: '同一个块要能按值找回同一个元素');
      expect(k1 == host.stickyBodyKey('h'), isFalse);
    });
  });

  group('StickyCollapseBar', () {
    testWidgets('显示标题与「收起」按钮，点击收起回调', (tester) async {
      // 点「收起」要真的回调出来（顶栏唯一的功能按钮）。
      var collapsed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StickyCollapseBar(
              colors: const DsColors(false),
              title: '已执行 3 步',
              onCollapse: () => collapsed = true,
            ),
          ),
        ),
      );

      expect(find.text('已执行 3 步'), findsOneWidget);
      expect(find.text('收起'), findsOneWidget);

      await tester.tap(find.text('收起'));
      await tester.pump();
      expect(collapsed, isTrue);
    });
  });

  test('标题行被回收后仍保持跟踪（顶栏不闪没）', () {
    final host = _Host();
    host.setStickyVisible(true);
    host.registerStickyBlock(
      'k1',
      StickyBlockEntry(
        title: '运行命令 · 长输出',
        onCollapse: () {},
        isExpanded: () => true,
        measureHeader: (_) => null,
        headerContext: () => null,
        bodyKey: const ValueKey<String>('b'),
      ),
    );
    host.trackStickyBlock('k1');
    expect(host.trackedEntry, isNotNull);

    host.detachStickyHeader('k1');
    expect(host.trackedEntry, isNotNull, reason: '被跟踪的块不能因为行回收而丢');
    expect(host.stickyTrackedKey, 'k1');
    expect(host.stickyTitle, '运行命令 · 长输出');

    // 未被跟踪的块：行回收就清掉，避免登记表只涨不落。
    host.registerStickyBlock(
      'k2',
      StickyBlockEntry(
        title: 'x',
        onCollapse: () {},
        isExpanded: () => true,
        measureHeader: (_) => null,
        headerContext: () => null,
        bodyKey: const ValueKey<String>('b'),
      ),
    );
    host.detachStickyHeader('k2');
    expect(host.stickyTrackedKey, 'k1');
  });

  group('组收起时解钉', () {
    testWidgets('收起工具组后粘性条不再挂着', (tester) async {
      final host = _Host();
      // 模拟组内某条命令行已展开并被跟踪
      host.trackStickyBlock('toolc1');
      host.setStickyVisible(true);
      expect(host.stickyTrackedKey, 'toolc1');

      final group = ChatMessage(
        role: 'process',
        text: '',
        seq: 1,
        toolCalls: [
          ToolCallInfo(callId: 'c1', name: 'bash', phrases: ['执行了命令']),
        ],
      );
      var toggled = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DsProcessGroup(
              group: group,
              colors: const DsColors(false),
              detail: WorkStepsDetail.detailed,
              expanded: true,
              stickyState: host,
              onToggle: () => toggled++,
            ),
          ),
        ),
      );

      await tester.tap(find.byType(InkWell).first);
      await tester.pump();

      expect(toggled, 1, reason: '仍然要把折叠动作转给上层');
      expect(host.stickyTrackedKey, isNull, reason: '收起后不该再跟踪任何块');
      expect(host.stickyVisible, isFalse);
    });
  });
}
