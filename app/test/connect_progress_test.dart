import 'package:dshchat/bridge/host_connect.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/connect_progress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(ConnectProgress p, {VoidCallback? onCancel}) => MaterialApp(
  home: Scaffold(
    body: ConnectProgressSheet(
      colors: const DsColors(false),
      progress: p,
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
}
