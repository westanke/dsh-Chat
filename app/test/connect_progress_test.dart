import 'package:dshchat/bridge/host_connect.dart';
import 'package:dshchat/bridge/endpoint_select.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/connect_progress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(
  ConnectProgress p, {
  VoidCallback? onCancel,
  String? title,
}) => MaterialApp(
  home: Scaffold(
    body: ConnectProgressSheet(
      colors: const DsColors(false),
      progress: p,
      title: title,
      onCancel: onCancel,
    ),
  ),
);

void main() {
  test('四个阶段的顺序固定：验证设备 → 选路 → 安全通道 → 读取工作区', () {
    expect(
      connectStepSpecs.map((e) => e.phase).toList(),
      [
        ConnectPhase.verifyDevice,
        ConnectPhase.pickRoute,
        ConnectPhase.secureChannel,
        ConnectPhase.loadWorkspace,
      ],
    );
  });

  test('选路提示档位与 EndpointKind 一致，不漏虚拟网/华为隧道', () {
    final hint = connectStepSpecs
        .firstWhere((e) => e.phase == ConnectPhase.pickRoute)
        .hint;
    expect(
      hint.split('>').length,
      EndpointKind.values.length,
      reason: '提示里的连接路径档位数须与择优枚举一致，防止新增路径后文案漂移',
    );
    expect(hint, contains('虚拟网'));
    expect(hint, contains('IPv6'));
    expect(hint, contains('华为隧道'));
  });

  test('阶段推进：之前算完成、当前步算进行中、之后算未开始', () {
    final p = ConnectProgress(hostName: 'x');
    expect(p.isCurrent(ConnectPhase.verifyDevice), isTrue);
    expect(p.isDone(ConnectPhase.loadWorkspace), isFalse);

    p.go(ConnectPhase.secureChannel, '10.22.29.60');
    expect(p.isDone(ConnectPhase.verifyDevice), isTrue);
    expect(p.isDone(ConnectPhase.pickRoute), isTrue);
    expect(p.isCurrent(ConnectPhase.secureChannel), isTrue);
    expect(p.detail, '10.22.29.60');

    p.allDone();
    expect(p.isCurrent(ConnectPhase.loadWorkspace), isFalse);
    expect(p.isDone(ConnectPhase.loadWorkspace), isTrue);
  });

  test('失败时记下错误且不再显示「进行中」', () {
    final p = ConnectProgress(hostName: 'x')..fail('boom');
    expect(p.failed, isTrue);
    expect(p.isCurrent(ConnectPhase.verifyDevice), isFalse);
  });

  testWidgets('面板把四步和当前细节都画出来', (tester) async {
    final p = ConnectProgress(hostName: 'wangke-PC')
      ..setVersionLine('桥 2.27.0')
      ..go(ConnectPhase.pickRoute, '命中 192.168.1.126:3090');
    await tester.pumpWidget(_host(p));
    await tester.pump();

    expect(find.text('切换主机'), findsOneWidget);
    expect(find.text('正在连接…'), findsOneWidget);
    expect(find.text('wangke-PC'), findsOneWidget);
    expect(find.text('桥 2.27.0'), findsOneWidget);
    for (final spec in connectStepSpecs) {
      expect(find.text(spec.title), findsOneWidget);
    }
    // 当前步展示真实细节，其余步显示提示语。
    expect(find.text('命中 192.168.1.126:3090'), findsOneWidget);
    expect(find.text(connectStepSpecs.first.hint), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('连上后显示已连接，失败后显示失败与原因', (tester) async {
    final p = ConnectProgress(hostName: 'wangke-PC')..allDone();
    await tester.pumpWidget(_host(p));
    expect(find.text('已连接'), findsOneWidget);

    p.fail('连接超时');
    await tester.pump();
    expect(find.text('连接失败'), findsOneWidget);
    expect(find.text('连接超时'), findsOneWidget);
  });

  testWidgets('标题随入口变化：连接页显示「连接主机」', (tester) async {
    final p = ConnectProgress(hostName: 'wangke-PC');
    await tester.pumpWidget(_host(p, title: '连接主机'));
    expect(find.text('连接主机'), findsOneWidget);
    expect(find.text('切换主机'), findsNothing);
  });

  test('面板关掉后异步链继续写入也不会 notify 已 dispose 的 notifier', () {
    final p = ConnectProgress(hostName: 'x');
    p.go(ConnectPhase.pickRoute, '命中地址');
    p.dispose();
    // 用户点了 X 后底层 connectHost 还在跑，下面这些写入必须静默作废。
    expect(() {
      p.go(ConnectPhase.secureChannel);
      p.setVersionLine('桥 3.0.3');
      p.allDone();
      p.fail('迟到的失败');
    }, returnsNormally);
    expect(p.failed, isFalse);
    expect(p.versionLine, isEmpty);
  });
}
