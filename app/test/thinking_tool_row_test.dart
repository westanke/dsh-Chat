// 「思考」伪工具行（bridge 在过程组里插 name='thinking' 的调用）的正文块。
//
// 2026-12-12 用户口径：「取消输出两个字，展示的内容区域大点，把翻译加上，上下区域也大点」。

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/tool_call.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/process_group.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeTranslator extends CotTranslator {
  _FakeTranslator() : super(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
  int calls = 0;

  @override
  Future<CotTranslationResult> translate(
    String text, {
    String? sessionId,
    String? sourceLanguage,
  }) async {
    calls++;
    return const CotTranslationResult.ok('这是译文');
  }
}

ToolCallInfo _thinking(String body) => ToolCallInfo(
  callId: 'th1',
  name: 'thinking',
  phrases: const ['思考'],
  summary: body.split('\n').first,
  resultText: body,
);

/// 正文卡里的那个 Text（标题行是 maxLines:1 的富文本，会把整段也塞进去，得排除）。
Finder _bodyText() => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      w.maxLines == null &&
      (w.data ?? '').contains('stale row keeps a dead key'),
);

const _body =
    'Let me inspect the widget tree first, then decide what to patch. '
    'The chat list is a two-direction sliver list and the jump uses a GlobalKey '
    'that gets remounted across slivers, so a stale row keeps a dead key.';

Widget _host(ToolCallInfo call, {CotTranslator? translator}) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: 360,
      child: DsToolRow(
        call: call,
        colors: const DsColors(false),
        allowDetail: true,
        translator: translator,
        sessionId: 's1',
      ),
    ),
  ),
);

void main() {
  testWidgets('思考行正文不带「输出」标签，点开就能看到正文', (tester) async {
    await tester.pumpWidget(_host(_thinking(_body)));
    await tester.tap(find.textContaining('思考').first);
    await tester.pumpAndSettle();
    expect(find.text('输出'), findsNothing, reason: '思考不是工具输出，不该有标签');
    expect(_bodyText(), findsOneWidget);
  });

  testWidgets('带翻译器时思考正文上方有「译」，点开译文出现在正文之前', (tester) async {
    final t = _FakeTranslator();
    await tester.pumpWidget(_host(_thinking(_body), translator: t));
    await tester.tap(find.textContaining('思考').first);
    await tester.pumpAndSettle();

    expect(find.text('译'), findsOneWidget);
    final chipY = tester.getCenter(find.text('译')).dy;
    final bodyY = tester.getCenter(_bodyText()).dy;
    expect(chipY, lessThan(bodyY));

    await tester.tap(find.text('译'));
    await tester.pumpAndSettle();
    expect(t.calls, 1);
    expect(find.text('这是译文'), findsOneWidget);
    expect(tester.getCenter(find.text('这是译文')).dy, lessThan(bodyY));
  });
}
