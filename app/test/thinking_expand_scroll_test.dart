// 展开思考全文 + 流式追加 + 上下滑：不许在布局/锁树期间 setState。
//
// 2026-12-12 用户报「在思考过程中点击展开思考按钮、上下滑动，正文区域整块变灰，
// 也无法恢复」。上游 asulada/dsh-Chat `496c202` 的复现探针钉住了两处框架违规
// （本仓同一份代码，已照修）：
//   1. `_ChatListState._onScrollNotification` 在内容尺寸变化引发的
//      `beginActivity` 里直接 `setState` → 「Build scheduled during frame」；
//   2. `StickyCollapseState.unregisterStickyBlock` 被 `StickyHeader.dispose()`
//      调到，树还锁着就 `notifyListeners` → 「setState called when widget tree
//      was locked」。
// 这两条在 debug 下是断言（真机 release 静默）；用例把动作顺序钉住：展开 →
// 边流边追加 → 往上滑 → 往下滑，还原任一修复即红。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_list.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

String _reasoning() {
  final b = StringBuffer();
  for (var i = 0; i < 40; i++) {
    b.writeln('第 $i 段推理：先看画布尺寸，再决定迁移用例。');
    if (i % 5 == 1) b.writeln('```dart\nfinal x = $i;\n```');
    if (i % 7 == 3) b.writeln('- 候选 $i\n- 候选 ${i + 1}');
  }
  return b.toString();
}

ChatState _state() {
  final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
  state.sessionId = 's1';
  state.messages = <ChatMessage>[
    for (var i = 1; i <= 4; i++)
      ChatMessage(role: 'user', text: '第 $i 条历史，撑一段高度。', seq: i),
    ChatMessage(role: 'user', text: '看下人物动作迁移进展', seq: 5),
    ChatMessage(
      role: 'assistant',
      text: '',
      reasoning: _reasoning(),
      streaming: true,
      seq: 6,
    ),
  ];
  return state;
}

void main() {
  testWidgets('展开思考全文后边流边滑：不喷 setState 时机错误', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.62;
    addTearDown(tester.view.reset);
    final state = _state();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ChatList(state: state, colors: DsColors(false))),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    // 点标题展开全文（思考还在流：标签是「思考」，不是「思考中」）。
    expect(find.text('思考'), findsOneWidget);
    await tester.tap(find.text('思考'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);

    // 思考继续写：每追加一段都会让内容尺寸变大（`applyNewDimensions` 派发
    // ScrollStart，正是第 1 条违规的触发点）。
    for (var k = 0; k < 3; k++) {
      state.messages.last.reasoning += '\n追加 $k 段推理：继续看。';
      state.notifyUi();
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.takeException(), isNull);
    }

    // 上下滑：行被回收 → 展开块的标题/展开体 dispose（第 2 条违规的触发点）。
    await tester.drag(find.byType(ChatList), const Offset(0, 300));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);

    await tester.drag(find.byType(ChatList), const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);

    await tester.drag(find.byType(ChatList), const Offset(0, 200));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });
}
