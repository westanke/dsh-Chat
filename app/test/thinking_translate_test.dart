// 思考块的翻译入口（2026-12-12 用户口径：「我还想看思考的翻译」）。
//
// 思考全文动辄几千像素，胶囊原来在正文底部 = 找不到。现在展开后胶囊贴在
// 正文**上方**，译文也紧跟胶囊渲染，点完不用再往下翻。

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_thinking.dart';
import 'package:dshchat/ui/translate_block.dart';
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

const _long =
    'Let me inspect the widget tree first, then decide what to patch. '
    'The chat list is a two-direction sliver list and the jump uses a GlobalKey '
    'that gets remounted across slivers, which duplicates the key.';

void main() {
  testWidgets('展开思考后「译」胶囊在正文上方，点开译文紧贴胶囊', (tester) async {
    final t = _FakeTranslator();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: ThinkingRow(
              text: _long,
              colors: const DsColors(false),
              translator: t,
              sessionId: 's1',
            ),
          ),
        ),
      ),
    );

    // 默认收起：没有胶囊。
    expect(find.text('译'), findsNothing);

    // 点标题展开全文。
    await tester.tap(find.textContaining('思考').first);
    await tester.pumpAndSettle();
    expect(find.text('译'), findsOneWidget);

    // 胶囊在思考正文之上（y 更小）。
    final chipY = tester.getCenter(find.text('译')).dy;
    final bodyY = tester.getCenter(find.textContaining('Let me inspect')).dy;
    expect(chipY, lessThan(bodyY));

    // 点胶囊：译文出现，且也在正文之上。
    await tester.tap(find.text('译'));
    await tester.pumpAndSettle();
    expect(t.calls, 1);
    expect(find.text('这是译文'), findsOneWidget);
    final transY = tester.getCenter(find.text('这是译文')).dy;
    expect(transY, lessThan(bodyY));
  });

  // 2026-12-13 00:15 鸿蒙真机：展开思考后红屏
  // 「A GlobalKey was used multiple times inside one widget's child list」，
  // 栈里是 BidiText ← _IncrementalMdView ← GptMarkdown ← DsMarkdownView ← DsTranslateBlock。
  // 原因：译文/胶囊按条件增删子项，槽位变化让 markdown 内部 SelectableText 被 retake。
  testWidgets('胶囊/译文显隐不改变子项数量，不触发 GlobalKey retake', (tester) async {
    final t = _FakeTranslator();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DsTranslateBlock(
            translator: t,
            text: 'A rather long thinking body that is worth translating.',
            colors: const DsColors(true),
            chipLeading: true,
            child: const SelectableText('A rather long thinking body.'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('译'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('译'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
