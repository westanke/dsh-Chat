// 「豁免」页签：版本豁免的授予/撤销必须把风险摆到明面上，且授予时一定要带
// acceptRisk —— 内核 `setVersionExemption` 没有它就拒绝，界面不该给一个点了
// 必然失败的按钮。
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/plugin_center.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/plugins_exemptions_tab.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:3090') {
    // 帧层守门 `_requirePluginManagement` 判的是能力位（`kernelAvailableOverride`
    // 只影响门面自己的 `available`），两处都要给。
    capabilities = const <String>['plugin-management-v1'];
  }

  final List<MapEntry<String, Map<String, dynamic>>> calls =
      <MapEntry<String, Map<String, dynamic>>>[];

  Map<String, List<String>> exemptions = <String, List<String>>{
    '@acme/plugin@1.0.0': <String>['0.9.0'],
  };
  String dshVersion = '0.9.0';

  /// 模拟桥把 dshVersion 填成桥版本、内核据此拒绝的场景。
  bool kernelRejectsRuntime = false;

  /// 拒绝走 ChangeResult.error 形态（旧桥把内核错误包进应答）。
  bool kernelRejectsAsChangeResult = false;

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    calls.add(MapEntry<String, Map<String, dynamic>>(type, payload));
    switch (type) {
      case 'plugin-version-exemptions':
        return <String, dynamic>{
          'exemptions': exemptions,
          'warnings': <String>[],
        };
      case 'host':
        return <String, dynamic>{
          'version': '2.24.0',
          'dshVersion': dshVersion,
          'cwd': '/home/u',
          'attachedSessions': 0,
          'canOpenPath': false,
        };
      case 'plugin-version-exemption-set':
        if (kernelRejectsRuntime) {
          if (kernelRejectsAsChangeResult) {
            // 旧桥形态：内核错误包进 ChangeResult.error 而不是抛异常。
            return <String, dynamic>{
              'application': 'failed',
              'changed': false,
              'error': <String, dynamic>{
                'code': 'PLUGIN_FAILED',
                'diagnostic': 'Cannot approve DSH 2.27.0: this application '
                    'runs DSH 0.2.2-rc.5. Use --dsh-version 0.2.2-rc.5.',
              },
            };
          }
          throw RequestException(
            'INTERNAL',
            'Cannot approve DSH 2.27.0: this application runs DSH 0.2.2-rc.5. '
                'Use --dsh-version 0.2.2-rc.5.',
          );
        }
        return <String, dynamic>{
          'application': 'applied',
          'changed': true,
        };
    }
    return <String, dynamic>{};
  }
}

PluginCenter _center(_FakeGateway gw) =>
    PluginCenter(gw, kernelAvailableOverride: true);

Future<void> _pump(WidgetTester tester, PluginCenter center) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PluginsExemptionsTab(
            center: center,
            colors: const DsColors(false),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('列出生效的豁免，并显示运行时版本', (tester) async {
    final gw = _FakeGateway();
    await _pump(tester, _center(gw));

    expect(find.text('@acme/plugin@1.0.0'), findsOneWidget);
    expect(find.text('DSH 0.9.0'), findsOneWidget);
    // 风险提示必须在页面上，不能只写在代码注释里。
    expect(find.textContaining('可能导致宿主崩溃或数据丢失'), findsOneWidget);
    gw.dispose();
  });

  testWidgets('没有豁免时给空态，不是空白', (tester) async {
    final gw = _FakeGateway()..exemptions = <String, List<String>>{};
    await _pump(tester, _center(gw));

    expect(find.text('当前没有生效的版本豁免'), findsOneWidget);
    gw.dispose();
  });

  testWidgets('撤销不发 acceptRisk（只有授予才需要）', (tester) async {
    final gw = _FakeGateway();
    await _pump(tester, _center(gw));

    tester.widget<TextButton>(find.widgetWithText(TextButton, '撤销')).onPressed!();
    await tester.pumpAndSettle();

    final sets = gw.calls.where(
      (c) => c.key == 'plugin-version-exemption-set',
    );
    expect(sets, hasLength(1));
    expect(sets.first.value['enabled'], false);
    expect(sets.first.value['packageVersion'], '@acme/plugin@1.0.0');
    expect(sets.first.value['runtimeVersion'], '0.9.0');
    expect(sets.first.value.containsKey('acceptRisk'), isFalse);
    gw.dispose();
  });

  testWidgets('未勾选风险确认时「放行」按钮不可点', (tester) async {
    final gw = _FakeGateway();
    await _pump(tester, _center(gw));

    tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, '新增豁免'))
        .onPressed!();
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, '@acme/x@2.0.0');
    await tester.pumpAndSettle();

    final grant = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '放行'),
    );
    expect(grant.onPressed, isNull, reason: '没确认风险就不许放行');

    // 勾上之后才可点。
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '放行'))
          .onPressed,
      isNotNull,
    );
    gw.dispose();
  });

  testWidgets('授予时带 acceptRisk=true 与当前运行时版本', (tester) async {
    final gw = _FakeGateway();
    await _pump(tester, _center(gw));

    tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, '新增豁免'))
        .onPressed!();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '@acme/x@2.0.0');
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, '放行'))
        .onPressed!();
    await tester.pumpAndSettle();

    final sets = gw.calls.where(
      (c) => c.key == 'plugin-version-exemption-set',
    );
    expect(sets, hasLength(1));
    expect(sets.first.value['enabled'], true);
    expect(sets.first.value['acceptRisk'], isTrue);
    expect(sets.first.value['packageVersion'], '@acme/x@2.0.0');
    expect(sets.first.value['runtimeVersion'], '0.9.0');
    gw.dispose();
  });

  test('门面拦住不带 acceptRisk 的授予，帧根本不发', () async {
    final gw = _FakeGateway();
    final center = _center(gw);
    await expectLater(
      center.setVersionExemption(
        packageVersion: '@acme/x@2.0.0',
        runtimeVersion: '0.9.0',
        enabled: true,
      ),
      throwsA(
        isA<RequestException>().having(
          (e) => e.code,
          'code',
          'RISK_NOT_ACCEPTED',
        ),
      ),
    );
    expect(
      gw.calls.where((c) => c.key == 'plugin-version-exemption-set'),
      isEmpty,
    );
    gw.dispose();
  });

  group('hasScope（hello.device.scopes 快照判权）', () {
    test('快照缺失不当「缺权」处理，缺了才报缺', () {
      final gw = _FakeGateway()..device = null;
      expect(gw.hasScope('settings.write'), isTrue, reason: '老桥不发 device，误拦比放过糟');
      gw.device = <String, dynamic>{'scopes': <String>['chat.read', 'chat.write']};
      expect(gw.hasScope('settings.write'), isFalse);
      gw.device = <String, dynamic>{'scopes': <String>['chat.read', 'settings.write']};
      expect(gw.hasScope('settings.write'), isTrue);
      gw.dispose();
    });
  });

  group('运行时版本提取（内核报错里抠真实版本）', () {
    test('认得出内核原文里的 this application runs DSH X', () {
      expect(
        PluginCenter.runtimeVersionFromKernelError(
          'Cannot approve DSH 2.27.0: this application runs DSH 0.2.2-rc.5. '
          'Use --dsh-version 0.2.2-rc.5.',
        ),
        '0.2.2-rc.5',
      );
    });

    test('认不出来的文案返回 null，不瞎猜', () {
      expect(PluginCenter.runtimeVersionFromKernelError('boom'), isNull);
      expect(PluginCenter.runtimeVersionFromKernelError(''), isNull);
    });
  });

  test('内核拒绝时抛出带真实版本的异常，不把英文原文丢给用户', () async {
    final gw = _FakeGateway()..kernelRejectsRuntime = true;
    final center = _center(gw);
    await expectLater(
      center.setVersionExemption(
        packageVersion: '@acme/x@2.0.0',
        runtimeVersion: '2.27.0',
        enabled: true,
        acceptRisk: true,
      ),
      throwsA(
        isA<RequestException>()
            .having((e) => e.code, 'code', 'RUNTIME_VERSION_MISMATCH')
            .having((e) => e.actualRuntimeVersion, 'actual', '0.2.2-rc.5'),
      ),
    );
    gw.dispose();
  });

  test('内核错误包在 ChangeResult.error 里时同样提取真实版本', () async {
    final gw = _FakeGateway()
      ..kernelRejectsRuntime = true
      ..kernelRejectsAsChangeResult = true;
    final center = _center(gw);
    await expectLater(
      center.setVersionExemption(
        packageVersion: '@acme/x@2.0.0',
        runtimeVersion: '2.27.0',
        enabled: true,
        acceptRisk: true,
      ),
      throwsA(
        isA<RequestException>()
            .having((e) => e.code, 'code', 'RUNTIME_VERSION_MISMATCH')
            .having((e) => e.actualRuntimeVersion, 'actual', '0.2.2-rc.5'),
      ),
    );
    gw.dispose();
  });
}
