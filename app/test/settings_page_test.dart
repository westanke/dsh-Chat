// 设置页单测：验证每个控件都真实接到 AppSettings（不是空开关）。
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/app_settings.dart';
import 'package:dshchat/design/l10n.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/settings_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 全局单例在测试间共享，逐项复位到默认值。
    appSettings.setThemeMode(AppThemeMode.system);
    appSettings.setFontScale(1.0);
    appSettings.setFontFollowsSystem(false);
    appSettings.setBusySendMode(BusySendMode.queue);
    appSettings.setDiagLog(true);
    // 2026-11-16 通用设置批次：新四项同样逐项复位。
    appSettings.setWorkStepsDetail(WorkStepsDetail.detailed);
    appSettings.setCollapseTiming(CollapseTiming.completion);
    appSettings.setFoldedReplies(FoldedReplies.all);
    appSettings.setCodeWorkView(false);
  });

  Future<void> pump(WidgetTester tester, {GatewayClient? gateway}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          colors: DsColors(false),
          gateway: gateway,
          onDisconnect: () async {},
        ),
      ),
    );
  }

  /// 展开某个分类：2026-12-12 起设置页按分类折叠，同一时刻只展开一个。
  Future<void> openCategory(WidgetTester tester, String title) async {
    final header = find.text(title);
    await tester.ensureVisible(header);
    await tester.pumpAndSettle();
    await tester.tap(header);
    await tester.pumpAndSettle();
  }

  testWidgets('按重要性排五个分类、默认只展开第一个', (tester) async {
    await pump(tester);
    for (final title in ['连接与设备', '工作区', '外观与语言', '对话与工作流', '通知', '诊断与关于']) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    // 默认展开第一类：连接分区的「连接」标题可见；其余分类内容不构建。
    expect(find.text('连接'), findsOneWidget);
    expect(find.text('界面语言'), findsNothing);
    expect(find.text('工作步骤展示'), findsNothing);
    expect(find.text('工作目录'), findsNothing);
    // 断开连接留在分类外，始终可见。
    expect(find.text('断开连接'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('同一时刻只展开一个分类', (tester) async {
    await pump(tester);
    await openCategory(tester, '外观与语言');
    expect(find.text('界面语言'), findsOneWidget);
    // 第一类被收起。
    expect(find.text('连接'), findsNothing);

    await openCategory(tester, '对话与工作流');
    expect(find.text('工作步骤展示'), findsOneWidget);
    expect(find.text('界面语言'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('工作步骤展示四档在窄屏拆两行、不溢出可点', (tester) async {
    // 360dp 窄屏是鸿蒙 Mate X6 的实测逻辑宽度：四档一行放不下。
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await pump(tester);
    await openCategory(tester, '对话与工作流');
    await tester.ensureVisible(find.text('完全展开'));
    await tester.pumpAndSettle();

    // 四档全部在树上（拆行后不靠横向滚动才可见）。
    for (final label in ['简洁', '标准', '详细', '完全展开']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(tester.takeException(), isNull);

    // 两行等分：四档的 x 中心应落在两个不同的行高上。
    final tops = <double>{
      for (final label in ['简洁', '标准', '详细', '完全展开'])
        tester.getCenter(find.text(label)).dy.roundToDouble(),
    };
    expect(tops.length, 2, reason: '四档应拆成两行');

    // 仍可点选（拆行不破坏回调）。
    await tester.tap(find.text('完全展开'));
    await tester.pump();
    expect(appSettings.workStepsDetail, WorkStepsDetail.verbose);
  });

  testWidgets('英文窄屏下分段药丸不溢出、长标签可换行', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    addTearDown(() => LocaleController.instance.debugForce(AppLanguage.zh));
    LocaleController.instance.debugForce(AppLanguage.en);

    await pump(tester);
    await openCategory(tester, 'Chat & workflow');
    await tester.ensureVisible(find.text('On next message'));
    await tester.pumpAndSettle();

    // 英文档位名完整在树上；有溢出的话 tester.takeException() 会拿到 RenderFlex 错误。
    for (final label in [
      'Concise',
      'Standard',
      'Detailed',
      'Fully expanded',
      'After reply',
      'On next message',
      'All replies',
      'Final answer only',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('theme segmented row actually changes AppSettings', (
    tester,
  ) async {
    await pump(tester);
    await openCategory(tester, '外观与语言');
    final dark = find.text('深色');
    await tester.ensureVisible(dark);
    await tester.tap(dark);
    await tester.pump();
    expect(appSettings.themeMode, AppThemeMode.dark);

    final light = find.text('浅色');
    await tester.ensureVisible(light);
    await tester.tap(light);
    await tester.pump();
    expect(appSettings.themeMode, AppThemeMode.light);
  });

  testWidgets('busy-send segmented row actually changes AppSettings', (
    tester,
  ) async {
    await pump(tester);
    await openCategory(tester, '对话与工作流');
    final steer = find.text('插话');
    await tester.ensureVisible(steer);
    await tester.tap(steer);
    await tester.pump();
    expect(appSettings.busySendMode, BusySendMode.steer);

    final queue = find.text('排队');
    await tester.ensureVisible(queue);
    await tester.tap(queue);
    await tester.pump();
    expect(appSettings.busySendMode, BusySendMode.queue);
  });

  testWidgets('font slider is wired and disabled when following system', (
    tester,
  ) async {
    await pump(tester);
    await openCategory(tester, '外观与语言');
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.onChanged, isNotNull);
    // 直接调用 onChanged 即验证它接的是 appSettings.setFontScale。
    slider.onChanged!(1.2);
    expect(appSettings.fontScale, 1.2);

    appSettings.setFontFollowsSystem(true);
    await tester.pump();
    final disabled = tester.widget<Slider>(find.byType(Slider));
    expect(disabled.onChanged, isNull);
  });

  testWidgets('diagnostics switch is wired', (tester) async {
    await pump(tester);
    await openCategory(tester, '诊断与关于');
    // 按行名取「记录诊断日志」那一行的 Switch：通用区新增过开关，
    // 用序号取太脆（asulada 版也踩过同样的坑）。
    final diagRow = find
        .ancestor(of: find.text('记录诊断日志'), matching: find.byType(Row))
        .first;
    final diag = tester.widget<Switch>(
      find.descendant(of: diagRow, matching: find.byType(Switch)),
    );
    expect(diag.value, isTrue);
    diag.onChanged!(false);
    expect(appSettings.diagLog, isFalse);
  });

  testWidgets('general section rows are wired to the new settings', (
    tester,
  ) async {
    await pump(tester);
    await openCategory(tester, '对话与工作流');
    // 工作步骤展示（四档）。
    await tester.ensureVisible(find.text('完全展开'));
    await tester.tap(find.text('完全展开'));
    await tester.pump();
    expect(appSettings.workStepsDetail, WorkStepsDetail.verbose);
    // verbose 时「收起后显示的回复」整行隐藏（verbose 从不折叠）。
    expect(find.text('收起后显示的回复'), findsNothing);
    await tester.tap(find.text('详细'));
    await tester.pump();
    expect(appSettings.workStepsDetail, WorkStepsDetail.detailed);

    // 收起时机。
    await tester.ensureVisible(find.text('下次有新消息时'));
    await tester.tap(find.text('下次有新消息时'));
    await tester.pump();
    expect(appSettings.collapseTiming, CollapseTiming.nextInput);

    // 收起后显示的回复（detailed 档下重新可见）。
    await tester.ensureVisible(find.text('仅最终回答'));
    await tester.tap(find.text('仅最终回答'));
    await tester.pump();
    expect(appSettings.foldedReplies, FoldedReplies.finalOnly);

    // 显示代码工作视图开关。按**行标题**定位，不按 Switch 序号 ——
    // 新增分区（iroh 隧道开关等）会改变序号，序号断言会假红。
    final workRow = find.ancestor(
      of: find.text('显示代码工作视图'),
      matching: find.byType(Row),
    );
    final workView = tester.widget<Switch>(
      find.descendant(of: workRow.first, matching: find.byType(Switch)),
    );
    expect(workView.value, isFalse);
    workView.onChanged!(true);
    expect(appSettings.codeWorkView, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('connection section shows device info, no permission chips', (
    tester,
  ) async {
    final gw = GatewayClient(baseUrl: 'http://192.168.1.10:3090')
      ..device = {
        'name': 'My Bridge',
        'id': 'dev-1',
        'scopes': ['chat.read', 'settings.read', 'mystery.scope'],
      };
    await pump(tester, gateway: gw);
    expect(find.text('My Bridge'), findsOneWidget);
    expect(find.text('dev-1'), findsOneWidget);
    // 3.0.0 取消设备权限体系：配对即全权限，不再消费/展示 scopes。
    expect(find.text('聊天读取'), findsNothing);
    expect(find.text('设置读取'), findsNothing);
    expect(find.text('mystery.scope'), findsNothing);
    // HTTP 明文警告出现。
    expect(find.textContaining('HTTP 明文连接'), findsOneWidget);
    // 诚实说明授权前提，不摆无法生效的开关。
    expect(find.textContaining('settings.write 授权'), findsOneWidget);
    expect(tester.takeException(), isNull);
    gw.dispose();
  });

  testWidgets('unconnected state shows a placeholder, not fake rows', (
    tester,
  ) async {
    await pump(tester);
    // 默认只展开「连接与设备」，工作区在别类里不构建 → 只有连接区一个空态。
    expect(find.text('未连接'), findsOneWidget);
    expect(find.text('配对后此处显示设备与授权信息'), findsOneWidget);
    expect(find.text('My Bridge'), findsNothing);
    // 展开工作区后同样给诚实空态（不是假行）。
    await openCategory(tester, '工作区');
    expect(find.text('未连接'), findsOneWidget);
  });

  testWidgets('disconnect asks for confirmation before invoking the callback', (
    tester,
  ) async {
    var calls = 0;
    // SettingsPage 必须是可 pop 的路由：_confirm 成功后会 Navigator.pop 回到上一页。
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SettingsPage(
                    colors: DsColors(false),
                    gateway: null,
                    onDisconnect: () async => calls++,
                  ),
                ),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();

    final button = find.text('断开连接');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('断开连接？'), findsOneWidget);
    expect(calls, 0); // 还没确认就不该清凭证
    await tester.tap(find.text('断开'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    // 确认后弹回上一页，设置页消失。
    expect(find.text('go'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关于页版本行读平台注入值（不写死，随发版同步）', (tester) async {
    // mock dsh/platform appVersion（与 platform.dart 同一通道名）。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dsh/platform'),
          (method) => method.method == 'appVersion'
              ? Future.value(<String, Object>{'version': '1.0.14', 'code': 15})
              : null,
        );
    await pump(tester);
    await openCategory(tester, '诊断与关于');
    await tester.pump();
    expect(find.text('版本 1.0.14+15'), findsOneWidget);
    // 拉不到版本时占位，不显示写死的旧号。
    await pump(tester);
    expect(find.textContaining('版本 1.0.13'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
