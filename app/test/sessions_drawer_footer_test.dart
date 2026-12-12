/// 抽屉底部主机卡：多服务端之后这里显示「当前主机名」，两颗按钮各走各的入口。
///
/// 真机反馈（2026-12-10）：设备名 + 两颗按钮挤在一行，名字被截成「DSH Chat ...」；
/// 而且换主机后仍显示设备名，两台桥下看不出现在连的是哪台。
library;

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/sessions_drawer_footer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> pumpFooter(
    WidgetTester tester, {
    required String label,
    VoidCallback? onSwitchHost,
    VoidCallback? onSettings,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SessionsDrawerFooter(
            colors: const DsColors(false),
            label: label,
            connectionLabel: '192.168.1.126:3090',
            connected: true,
            onOpenSettings: onSettings ?? () {},
            onSwitchHost: onSwitchHost ?? () {},
            onClose: () {},
          ),
        ),
      ),
    );
  }

  testWidgets('显示传入的主机名与连接地址', (tester) async {
    await pumpFooter(tester, label: 'wangke-PC');
    expect(find.text('wangke-PC'), findsOneWidget);
    expect(find.text('192.168.1.126'), findsOneWidget);
  });

  testWidgets('非默认端口才显示端口', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SessionsDrawerFooter(
            colors: const DsColors(false),
            label: 'Def-4C8G11700',
            connectionLabel: '10.22.29.60:1838',
            connected: true,
            onOpenSettings: () {},
            onSwitchHost: () {},
            onClose: () {},
          ),
        ),
      ),
    );
    expect(find.text('10.22.29.60:1838'), findsOneWidget);
  });

  testWidgets('回环地址显示成「iroh 隧道」', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SessionsDrawerFooter(
            colors: const DsColors(false),
            label: 'wangke-PC',
            connectionLabel: '127.0.0.1:38201',
            connected: true,
            onOpenSettings: () {},
            onSwitchHost: () {},
            onClose: () {},
          ),
        ),
      ),
    );
    expect(find.text('iroh 隧道'), findsOneWidget);
  });

  testWidgets('切换主机与设置是两颗独立按钮', (tester) async {
    var switched = 0;
    var settings = 0;
    await pumpFooter(
      tester,
      label: 'wangke-PC',
      onSwitchHost: () => switched++,
      onSettings: () => settings++,
    );
    await tester.tap(find.byTooltip('切换主机'));
    await tester.tap(find.byTooltip('设置'));
    expect(switched, 1);
    expect(settings, 1);
  });

  testWidgets('名字给足宽度：不被两颗按钮挤成省略号', (tester) async {
    await pumpFooter(tester, label: 'Def-4C8G11700');
    final text = tester.widget<Text>(find.text('Def-4C8G11700'));
    expect(text.overflow, TextOverflow.ellipsis);
    // 抽屉 288dp 宽时这颗名字至少能放下 12 个 ASCII 字符：
    final box = tester.renderObject<RenderBox>(find.text('Def-4C8G11700'));
    expect(box.size.width, greaterThan(100));
  });

  testWidgets('IPv6 地址不被按冒号切成断片（真机反馈 2026-12-12）', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SessionsDrawerFooter(
            colors: const DsColors(false),
            label: 'wangke-PC',
            connectionLabel: '[2409:8a74:8884:c780:dba1:5303:4399:2aa9]:3090',
            connected: true,
            onOpenSettings: () {},
            onSwitchHost: () {},
            onClose: () {},
          ),
        ),
      ),
    );
    expect(find.text('[2409:…:2aa9]'), findsOneWidget);
    expect(find.textContaining('[2409'), findsOneWidget);
  });

  testWidgets('iroh 回环仍显示成「iroh 隧道」', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SessionsDrawerFooter(
            colors: const DsColors(false),
            label: 'wangke-PC',
            connectionLabel: '127.0.0.1:43777',
            connected: true,
            onOpenSettings: () {},
            onSwitchHost: () {},
            onClose: () {},
          ),
        ),
      ),
    );
    expect(find.text('iroh 隧道'), findsOneWidget);
  });
}
