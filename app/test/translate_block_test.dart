// 「译」按钮的 widget 回归。
//
// 覆盖三件：值不值得出按钮（纯函数）、点一下翻出来再点一下收回、能力消失时点下去
// 只得到一句提示而不是崩溃。真实的网络翻译不在单测里（需要装了翻译 bundle 的桥）。

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/translate_block.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 一个可控的翻译器：不连桥，`translate` 直接回预设结果。
class _FakeTranslator extends CotTranslator {
  _FakeTranslator({this.result = const CotTranslationResult.ok('译文')})
    : super(GatewayClient(baseUrl: 'http://127.0.0.1:1'));

  CotTranslationResult result;
  int calls = 0;
  String? lastText;

  @override
  Future<CotTranslationResult> translate(
    String text, {
    String? sessionId,
    String? sourceLanguage,
  }) async {
    calls++;
    lastText = text;
    return result;
  }
}

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(
    body: SizedBox(width: 360, child: child),
  ),
);

void main() {
  group('shouldOfferTranslation', () {
    test('空 / 纯空白不出按钮', () {
      expect(shouldOfferTranslation(''), isFalse);
      expect(shouldOfferTranslation('   \n\t '), isFalse);
    });

    test('太短（低于 minChars）不出按钮', () {
      expect(shouldOfferTranslation('ok'), isFalse);
      expect(shouldOfferTranslation('你好'), isFalse);
      // 正好到阈值就出。
      expect(shouldOfferTranslation('abcdefgh'), isTrue);
    });

    test('中文按字计数，长段落出按钮', () {
      expect(shouldOfferTranslation('这是一段需要翻译的思考内容'), isTrue);
    });

    test('自定义阈值生效', () {
      expect(shouldOfferTranslation('abc', minChars: 3), isTrue);
      expect(shouldOfferTranslation('abc', minChars: 4), isFalse);
    });
  });

  group('DsTranslateBlock', () {
    testWidgets('初始只有原文 + 「译」按钮，没有译文', (tester) async {
      final t = _FakeTranslator();
      await tester.pumpWidget(
        _host(
          DsTranslateBlock(
            translator: t,
            text: 'hello world, this is long enough',
            colors: const DsColors(true),
            child: const Text('原文'),
          ),
        ),
      );
      expect(find.text('原文'), findsOneWidget);
      expect(find.text('译'), findsOneWidget);
      expect(find.text('译文'), findsNothing);
      expect(t.calls, 0);
    });

    testWidgets('点一下翻出来，再点一下收回（不重复请求）', (tester) async {
      final t = _FakeTranslator();
      await tester.pumpWidget(
        _host(
          DsTranslateBlock(
            translator: t,
            text: 'hello world, this is long enough',
            colors: const DsColors(true),
            child: const Text('原文'),
          ),
        ),
      );
      await tester.tap(find.text('译'));
      await tester.pumpAndSettle();
      expect(find.text('译文'), findsOneWidget);
      expect(t.calls, 1);
      // 发给内核的是纯文本，不是 child 渲染出来的东西。
      expect(t.lastText, 'hello world, this is long enough');

      // 收回：译文消失，但不再打一次请求。
      await tester.tap(find.text('译'));
      await tester.pumpAndSettle();
      expect(find.text('译文'), findsNothing);
      expect(t.calls, 1);
    });

    testWidgets('翻译失败时显示原因，不崩、不显示译文', (tester) async {
      final t = _FakeTranslator(
        result: const CotTranslationResult.failed('主机没有选中这个目标语言'),
      );
      await tester.pumpWidget(
        _host(
          DsTranslateBlock(
            translator: t,
            text: 'hello world, this is long enough',
            colors: const DsColors(true),
            child: const Text('原文'),
          ),
        ),
      );
      await tester.tap(find.text('译'));
      await tester.pumpAndSettle();
      expect(find.text('主机没有选中这个目标语言'), findsOneWidget);
      expect(find.text('译文'), findsNothing);
      // 原文还在 —— 失败不该把内容吃掉。
      expect(find.text('原文'), findsOneWidget);
    });

    testWidgets('文本变了旧译文作废（流式追加场景）', (tester) async {
      final t = _FakeTranslator();
      Widget build(String text) => _host(
        DsTranslateBlock(
          translator: t,
          text: text,
          colors: const DsColors(true),
          child: Text(text),
        ),
      );
      await tester.pumpWidget(build('hello world, this is long enough'));
      await tester.tap(find.text('译'));
      await tester.pumpAndSettle();
      expect(find.text('译文'), findsOneWidget);

      // 文本追加一段：旧译文不能继续挂着（它对应的是旧文本）。
      await tester.pumpWidget(build('hello world, this is long enough, now longer'));
      await tester.pumpAndSettle();
      expect(find.text('译文'), findsNothing);
    });
  });
}
