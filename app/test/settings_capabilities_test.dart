/// 设置页「能力位」分区 widget 回归（2026-12-22）。
///
/// 全量展示 60 位；必要位置灰且锁定开、服务端无能力位锁定关、
/// 服务端有能力的非必要位可拨动并写回 AppSettings。
library;

import 'package:dshchat/bridge/capabilities.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/app_settings.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/settings_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('能力位分类全量展示，锁定规则与开关写入正确', (tester) async {
    // 窄屏（346dp）可读性：默认分组收起，逐组展开后仍不许溢出。
    tester.view.physicalSize = const Size(1080, 2440);
    tester.view.devicePixelRatio = 3.13;
    addTearDown(tester.view.reset);

    const providedBit = DsCapabilities.commands;
    const essentialBit = DsCapabilities.sessionList;
    const missingBit = DsCapabilities.fileWrite;
    addTearDown(() => appSettings.setCapabilityEnabled(providedBit, true));

    final gw = GatewayClient(baseUrl: 'http://127.0.0.1:1')
      ..capabilities = [providedBit, essentialBit];
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          colors: DsColors(false),
          gateway: gw,
          onDisconnect: () async {},
        ),
      ),
    );

    // 展开最后一类「能力位」（同一时刻只展开一类，先滚到可见）。
    await tester.ensureVisible(find.text('能力位'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('能力位'));
    await tester.pumpAndSettle();

    // 默认全收起：组标题可见，能力位行不构建。
    expect(find.text('会话 · 15'), findsOneWidget);
    expect(find.textContaining(RegExp('^session-list-v1 ·')), findsNothing);

    // 按分组标题逐组展开（手机上次看一组，不一次铺 60 行）。
    const groupLabels = <String, String>{
      'session': '会话',
      'workspace': '工作区',
      'model': '模型与命令',
      'hitl': '人工确认',
      'jobs': '后台任务',
      'files': '文件与附件',
      'speech': '语音',
      'goal': '目标',
      'plugins': '插件',
      'device': '设备',
      'schedule': '定时任务',
      'kernel': '内核与传输',
      'dsbot': 'DS Bot',
      'other': '其它客户端能力',
    };
    for (final group in kCapabilityGroups) {
      final count = kCapabilityMetas.where((m) => m.group == group).length;
      final title = find.text('${groupLabels[group]} · $count');
      await tester.ensureVisible(title);
      await tester.tap(title);
      await tester.pumpAndSettle();
    }

    // 位名互为子串（history-v1 / subagent-history-v1），用锚定开头的正则精确定位。
    Pattern bitLine(String bit) => RegExp('^${RegExp.escape(bit)} ·');

    for (final meta in kCapabilityMetas) {
      expect(
        find.textContaining(bitLine(meta.bit)),
        findsOneWidget,
        reason: '全量展示：${meta.bit}',
      );
    }

    Switch swFor(String bit) {
      final row = find.ancestor(
        of: find.textContaining(bitLine(bit)),
        matching: find.byType(Row),
      );
      return tester.widget<Switch>(
        find.descendant(of: row, matching: find.byType(Switch)),
      );
    }

    // 必要功能：锁定开。
    final essential = swFor(essentialBit);
    expect(essential.value, isTrue);
    expect(essential.onChanged, isNull);

    // 服务端无能力：锁定关、只展示。
    final missing = swFor(missingBit);
    expect(missing.value, isFalse);
    expect(missing.onChanged, isNull);

    // 服务端有能力的非必要位：可拨动、写回偏好。
    final provided = swFor(providedBit);
    expect(provided.value, isTrue);
    expect(provided.onChanged, isNotNull);
    provided.onChanged!(false);
    await tester.pumpAndSettle();
    expect(appSettings.capabilityEnabled(providedBit), isFalse);
    expect(tester.takeException(), isNull, reason: '窄屏展开全部分组后不应有布局溢出');
  });
}
