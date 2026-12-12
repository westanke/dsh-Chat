// 抽屉头部：288 宽的抽屉里英文「New chat」更宽，品牌名曾被挤成「DSH C…」。
// 现在用 FittedBox 缩放，名称必须完整显示（2026-12-12 真机反馈）。
import 'package:dshchat/design/l10n.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/drawer_toolbar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: DsSpacing.drawerWidth,
            child: DrawerToolbar(
              colors: DsColors(false),
              onNewChat: () {},
              onSwitchHost: () {},
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('英文窄抽屉里品牌名完整显示、不被省略号截断', (tester) async {
    addTearDown(() => LocaleController.instance.debugForce(AppLanguage.zh));
    LocaleController.instance.debugForce(AppLanguage.en);

    await pump(tester);
    final title = find.text('DSH Chat');
    expect(title, findsOneWidget);
    // 标题在 FittedBox 里（不再走 TextOverflow.ellipsis）。
    expect(
      find.ancestor(of: title, matching: find.byType(FittedBox)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    // 「新对话」胶囊与切换主机按钮仍在。
    expect(find.text('New chat'), findsOneWidget);
    expect(find.byIcon(Icons.swap_horiz), findsOneWidget);
  });

  testWidgets('中文窄抽屉同样完整', (tester) async {
    addTearDown(() => LocaleController.instance.debugForce(AppLanguage.zh));
    LocaleController.instance.debugForce(AppLanguage.zh);

    await pump(tester);
    expect(find.text('DSH Chat'), findsOneWidget);
    expect(find.text('新对话'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
