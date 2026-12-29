// 注入上下文折叠块（2026-12-29：手机端显示所有上下文，默认折叠）。
//
// 三层：① ContextSource 解析（kind/form 保留、user 不当上下文）；
// ② 行派生产出 ContextRow（key `ctx<seq>`，不切轮、不被收起档过滤掉）；
// ③ widget：默认折叠时正文不可见、标题可见，点开出现正文。
library;

import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/design/app_settings.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_row_gap.dart';
import 'package:dshchat/ui/chat_rows.dart';
import 'package:dshchat/ui/context_message_item.dart';
import 'package:dshchat/ui/work_steps.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

ChatMessage _context(String text, {int seq = 10, String kind = 'runtime-context'}) =>
    ChatMessage(
      role: 'context',
      text: text,
      seq: seq,
      contextSource: ContextSource(kind: kind, form: 'snapshot'),
    );

ChatRowsInput _input(List<ChatMessage> messages) => ChatRowsInput(
  messages: messages,
  folded: FoldedReplies.finalOnly,
  streaming: false,
  hasMoreHistory: false,
  historyTruncated: false,
  streamingProcess: null,
  streamReasoning: '',
  maxTokensNotice: false,
  linkError: null,
);

void main() {
  group('ContextSource 解析', () {
    test('kind != user 产出 ContextSource，保留 kind 与 form', () {
      final s = contextSourceOf({'kind': 'skill-catalog', 'form': 'catalog'});
      expect(s?.kind, 'skill-catalog');
      expect(s?.form, 'catalog');
    });

    test('user / 缺省 kind / 非 Map → 不是上下文', () {
      expect(contextSourceOf({'kind': 'user'}), isNull);
      expect(contextSourceOf({'kind': 'user', 'form': 'notice'}), isNull);
      expect(contextSourceOf(<String, dynamic>{}), isNull);
      expect(contextSourceOf('user'), isNull);
      expect(contextSourceOf(null), isNull);
    });
  });

  group('行派生', () {
    test('role=context 产出 ContextRow，key=ctx<seq>，不当作轮起点', () {
      final messages = <ChatMessage>[
        ChatMessage(role: 'user', text: '问', seq: 1),
        _context('runtime snapshot', seq: 2),
        ChatMessage(role: 'assistant', text: '答', seq: 3),
      ];
      final rows = deriveRows(_input(messages));
      expect(rows.map((r) => r.runtimeType).toList(), [
        UserRow,
        ContextRow,
        AssistantRow,
      ]);
      final ctx = rows.whereType<ContextRow>().single;
      expect(ctx.key, 'ctx2');
      expect(ctx.stable, isTrue);
      // 上下文不计入轮起点：仍只有一条 user 开启一轮。
      final turns = turnsOf(messages);
      expect(turns.length, 1);
      expect(turns.single.start, 0);
      expect(turns.single.end, 3);
      // 轮内没有过程组 → 不出轮尾行；上下文在 finalOnly 下仍可见。
      expect(rows.whereType<TurnEndRow>(), isEmpty);
    });

    test('轮内上下文不被「收起后只留最终回答」过滤掉', () {
      final messages = <ChatMessage>[
        ChatMessage(role: 'user', text: '问', seq: 1),
        _context('ctx', seq: 2),
        ChatMessage(role: 'assistant', text: '中间稿', seq: 3),
        ChatMessage(role: 'assistant', text: '最终回答', seq: 4),
      ];
      final visible = visibleMessagesOf(
        messages,
        FoldedReplies.finalOnly,
        false,
      );
      expect(visible.map((m) => m.role).toList(), [
        'user',
        'context',
        'assistant',
      ]);
      expect(visible.last.text, '最终回答');
    });

    test('上下文行与相邻行间距走同一轮默认档（8）', () {
      final userRow = UserRow(
        ChatMessage(role: 'user', text: '问', seq: 1),
        index: 0,
      );
      final ctx = _context('x', seq: 2);
      final ctxRow = ContextRow(ctx, index: 1);
      expect(chatRowGapBefore(ctxRow, userRow), DsSpacing.chatGapSameTurn);
    });
  });

  group('ContextMessageItem widget', () {
    Widget host(ChatMessage m) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: 360,
            child: ContextMessageItem(message: m, colors: const DsColors(false)),
          ),
        ),
      ),
    );

    testWidgets('默认折叠：标题可见，正文不可见', (tester) async {
      await tester.pumpWidget(host(_context('SECRET-CONTEXT-BODY')));
      expect(find.text('上下文 · runtime-context'), findsOneWidget);
      expect(find.textContaining('SECRET-CONTEXT-BODY'), findsNothing);
    });

    testWidgets('点开后展开正文，再点收起', (tester) async {
      await tester.pumpWidget(host(_context('SECRET-CONTEXT-BODY', kind: 'skill-catalog')));
      await tester.tap(find.text('上下文 · skill-catalog'));
      await tester.pump();
      expect(find.textContaining('SECRET-CONTEXT-BODY'), findsOneWidget);

      await tester.tap(find.text('上下文 · skill-catalog'));
      await tester.pump();
      expect(find.textContaining('SECRET-CONTEXT-BODY'), findsNothing);
    });
  });
}
