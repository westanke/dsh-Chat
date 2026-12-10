// 顶部粘性收起条的测试（2026-11-30）。
//
// 需求：展开块（工具过程组 / 思考全文）内容多，用户下滑查看后想收缩，
// 但必须滑回展开处才点得到那个小箭头。现在收起按钮滑出视口顶后钉在顶部，
// 正文继续可滑。
//
// 规则（用户拍板）：
//   - 同时只跟踪一个块：展开新块时旧块解除锁定但保持展开；
//   - 点顶栏「收起」后由列表侧补偿滚动位置，视线不跳。

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_sticky_collapse.dart';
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
          headerKey: GlobalKey(),
          bodyKey: GlobalKey(),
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
          headerKey: GlobalKey(),
          bodyKey: GlobalKey(),
        ),
      );
      host.registerStickyBlock(
        'b',
        StickyBlockEntry(
          title: 'B',
          onCollapse: () => bOpen = false,
          isExpanded: () => bOpen,
          headerKey: GlobalKey(),
          bodyKey: GlobalKey(),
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
          headerKey: GlobalKey(),
          bodyKey: GlobalKey(),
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
          headerKey: GlobalKey(),
          bodyKey: GlobalKey(),
        ),
      );
      host.trackStickyBlock('g');
      host.setStickyVisible(true);

      host.unregisterStickyBlock('g');
      expect(host.trackedEntry, isNull);
      expect(host.stickyVisible, isFalse);
    });

    test('展开体的定位键按 key 稳定', () {
      final host = _Host();
      final k1 = host.stickyBodyKey('g');
      final k2 = host.stickyBodyKey('g');
      expect(identical(k1, k2), isTrue);
      expect(identical(k1, host.stickyBodyKey('h')), isFalse);
    });
  });

  group('StickyCollapseBar', () {
    testWidgets('显示标题与「收起」按钮，点击收起回调', (tester) async {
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
    var collapsed = false;
    host.registerStickyBlock(
      'k1',
      StickyBlockEntry(
        title: '运行命令 · 长输出',
        onCollapse: () => collapsed = true,
        isExpanded: () => true,
        headerKey: GlobalKey(),
        bodyKey: GlobalKey(),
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
        headerKey: GlobalKey(),
        bodyKey: GlobalKey(),
      ),
    );
    host.detachStickyHeader('k2');
    expect(host.stickyTrackedKey, 'k1');
  });
}
