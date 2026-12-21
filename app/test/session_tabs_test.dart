// 会话侧栏 TAB 去重与红屏回归：顶栏已有成员/待办入口，面板不再重复「团队」「任务」；
// 面板内的 TAB 头与条目不许持 GlobalKey（见 PITFALLS §3 与
// chat_list_global_key_recovery_test.dart 的同类机制）。
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/session_tabs_sheet.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

List<SessionTab> _tabs(int count) => [
      for (var i = 0; i < count; i++)
        SessionTab(
          label: 'TAB $i',
          icon: Icons.circle,
          builder: (_, _, _) => Text('内容 $i'),
        ),
    ];

Widget _app(ChatState state, List<SessionTab> tabs, {double pad = 0}) =>
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(padding: EdgeInsets.all(pad)),
        child: Scaffold(
          body: SessionTabsSheet(
            state: state,
            colors: DsColors(false),
            tabs: tabs,
            embedded: true,
          ),
        ),
      ),
    );

/// 面板子树里业务代码挂的 GlobalKey：failed 元素会残留在框架的身份注册表与
/// InheritedWidget._dependents 里，下一帧撞 framework.dart:6441 断言红屏。
/// Scrollable 等框架内部件自己带的 GlobalKey 不算业务风险，按类型排除。
bool _hasBusinessGlobalKey(Element root) {
  var found = false;
  void visit(Element e) {
    if (found) return;
    if (e.widget.key is GlobalKey &&
        (e.widget.runtimeType.toString() == '_TabBar' ||
            e.widget is KeyedSubtree)) {
      found = true;
      return;
    }
    e.visitChildren(visit);
  }

  visit(root);
  return found;
}

void main() {
  test('会话侧栏不再包含团队/任务 TAB', () {
    final labels = sessionTabsOf().map((t) => t.label).toList();
    expect(labels, isNot(contains('团队')));
    expect(labels, isNot(contains('任务')));
    // 「插件」已提到外层统一 TAB，内层不再画第二排「信息/插件」。
    expect(labels, containsAll(<String>['信息', '插件', '统计', '轨迹']));
  });

  testWidgets('TAB 头零 GlobalKey，tabs 增删与 InheritedWidget 更新不红屏',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
    addTearDown(state.dispose);

    await tester.pumpWidget(_app(state, _tabs(4)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      _hasBusinessGlobalKey(tester.element(find.byType(SessionTabsSheet))),
      isFalse,
      reason: 'TAB 头与条目不许持 GlobalKey',
    );

    // appSettings.codeWorkView 开关会让 TAB 数量在 4/5 间切换，旧实现的
    // _keys 会整体重建为新的 GlobalKey 列表。
    await tester.pumpWidget(_app(state, _tabs(5)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      _hasBusinessGlobalKey(tester.element(find.byType(SessionTabsSheet))),
      isFalse,
    );

    // 触发 MediaQuery notifyClients：若有 failed 元素残留在 _dependents，
    // 这里会撞 framework.dart:6441 的 ancestor == this 断言。
    await tester.pumpWidget(_app(state, _tabs(5), pad: 12));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 翻页仍跟手：头栏监听 ValueNotifier 而非 GlobalKey.currentState。
    await tester.tap(find.text('TAB 1'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('内容 1'), findsOneWidget);
  });
}
