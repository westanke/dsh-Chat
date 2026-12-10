import 'package:dshchat/bridge/questions.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/hitl_state.dart';
import 'package:dshchat/ui/question_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 多题提问卡的分页（用户 2026-12-11 口径）：≥2 题时一次显示一题，
/// 顶部「第 n / m 题」+ 上一题/下一题，翻页不丢已选答案。
PendingQuestion _multi(int count) => PendingQuestion(
  callId: 'call-1',
  sessionId: 's1',
  rpcId: 'rpc-1',
  questions: [
    for (var i = 1; i <= count; i++)
      UserQuestion(
        id: 'q$i',
        question: '第 $i 个问题？',
        options: [
          UserQuestionOption(label: '选项$i-A'),
          UserQuestionOption(label: '选项$i-B'),
        ],
      ),
  ],
);

Widget _panel(HitlState hitl, void Function(List<QuestionAnswerItem>) onAnswer) =>
    MaterialApp(
      home: Scaffold(
        body: HitlPanel(
          state: hitl,
          sessionId: 's1',
          colors: const DsColors(false),
          onAnswer: (_, answers) => onAnswer(answers),
          onDecide: (_, _) {},
        ),
      ),
    );

void main() {
  testWidgets('三题只显示当前题，上一题/下一题切换', (tester) async {
    final hitl = HitlState()..onQuestionRequested(_multi(3));
    await tester.pumpWidget(_panel(hitl, (_) {}));

    expect(find.text('第 1 / 3 题'), findsOneWidget);
    expect(find.text('第 1 个问题？'), findsOneWidget);
    expect(find.text('第 2 个问题？'), findsNothing);

    await tester.tap(find.text('下一题'));
    await tester.pump();
    expect(find.text('第 2 / 3 题'), findsOneWidget);
    expect(find.text('第 2 个问题？'), findsOneWidget);
    expect(find.text('第 1 个问题？'), findsNothing);

    await tester.tap(find.text('上一题'));
    await tester.pump();
    expect(find.text('第 1 / 3 题'), findsOneWidget);
    expect(find.text('第 1 个问题？'), findsOneWidget);
  });

  testWidgets('翻页后已选答案保留，提交聚合全部三题', (tester) async {
    final hitl = HitlState()..onQuestionRequested(_multi(3));
    List<QuestionAnswerItem>? captured;
    await tester.pumpWidget(_panel(hitl, (a) => captured = a));

    await tester.tap(find.text('选项1-A'));
    await tester.pump();
    await tester.tap(find.text('下一题'));
    await tester.pump();
    await tester.tap(find.text('选项2-B'));
    await tester.pump();
    await tester.tap(find.text('下一题'));
    await tester.pump();
    await tester.tap(find.text('选项3-A'));
    await tester.pump();

    // 回到第一题，选项仍处于选中态。
    await tester.tap(find.text('上一题'));
    await tester.pump();
    await tester.tap(find.text('上一题'));
    await tester.pump();
    final picked = tester.widget<FilterChip>(
      find.widgetWithText(FilterChip, '选项1-A'),
    );
    expect(picked.selected, isTrue);

    await tester.tap(find.text('提交'));
    await tester.pump();
    expect(captured?.map((e) => e.id).toList(), ['q1', 'q2', 'q3']);
    expect(captured![0].selected, ['选项1-A']);
    expect(captured![1].selected, ['选项2-B']);
    expect(captured![2].selected, ['选项3-A']);
  });

  testWidgets('单题不分页，也没有上一题/下一题', (tester) async {
    final hitl = HitlState()..onQuestionRequested(_multi(1));
    await tester.pumpWidget(_panel(hitl, (_) {}));

    expect(find.textContaining('第 1 / 1 题'), findsNothing);
    expect(find.text('上一题'), findsNothing);
    expect(find.text('下一题'), findsNothing);
    expect(find.text('第 1 个问题？'), findsOneWidget);
  });

  testWidgets('未答完时提示还剩几题', (tester) async {
    final hitl = HitlState()..onQuestionRequested(_multi(2));
    await tester.pumpWidget(_panel(hitl, (_) {}));

    expect(find.text('还有 2 题未选择'), findsOneWidget);
    await tester.tap(find.text('选项1-A'));
    await tester.pump();
    expect(find.text('还有 1 题未选择'), findsOneWidget);
  });
}
