// 抽屉筛选行的胶囊文案：四档各用各的键（2026-12-12 抽键时 unread 误用了
// 「验证设备」的 sessions.s153，界面显示成 Verify device / 验证设备，这里钉住）。
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/drawer_filter_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, DrawerFilter filter) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DrawerFilterBar(
            colors: DsColors(false),
            filter: filter,
            onFilter: (_) {},
            runningCount: 1,
            pendingCount: 0,
            unreadCount: 2,
            scopeLabel: '全部对话',
            onScopeTap: () {},
          ),
        ),
      ),
    );
  }

  testWidgets('四档胶囊文案各就各位（未读不能显示成验证设备）', (tester) async {
    await pump(tester, DrawerFilter.all);
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('运行中 1'), findsOneWidget);
    expect(find.text('待确认'), findsOneWidget);
    expect(find.text('未读 2'), findsOneWidget);
    expect(find.text('验证设备'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点未读胶囊回调 unread', (tester) async {
    DrawerFilter? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DrawerFilterBar(
            colors: DsColors(false),
            filter: DrawerFilter.all,
            onFilter: (f) => picked = f,
            runningCount: 0,
            pendingCount: 0,
            unreadCount: 0,
            scopeLabel: '全部对话',
            onScopeTap: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('未读'));
    expect(picked, DrawerFilter.unread);
  });
}
