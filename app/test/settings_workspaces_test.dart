// 设置页「工作区」分区单测：注销必须先确认、文案要说清「不动磁盘」、
// 老桥（没有 workspace-manage-v1）不给假按钮。
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/workspace_manage.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/settings_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 只拦 request，其余走真实实现（工作区列表也走 request）。
class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:3090');

  final List<MapEntry<String, Map<String, dynamic>>> calls =
      <MapEntry<String, Map<String, dynamic>>>[];

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    calls.add(MapEntry<String, Map<String, dynamic>>(type, payload));
    switch (type) {
      case 'workspaces':
        return <String, dynamic>{
          'workspaces': <Object?>[
            <String, dynamic>{
              'id': 'ws-1',
              'title': '手机工作区',
              'rootId': 'root-1',
              'path': '/home/u/proj',
            },
          ],
        };
      case 'workspace-delete':
        return <String, dynamic>{'workspaceId': payload['workspaceId']};
      case 'workspace-update':
        return <String, dynamic>{
          'workspace': <String, dynamic>{
            'id': payload['workspaceId'],
            'title': payload['name'],
            'rootId': 'root-1',
            'path': '/home/u/proj',
          },
        };
    }
    return <String, dynamic>{};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  Future<void> pump(WidgetTester tester, GatewayClient? gateway) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          colors: DsColors(false),
          gateway: gateway,
          onDisconnect: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 2026-12-12 起工作区是独立分类且默认收起，先滚到它再展开。
    final header = find.text('工作区').first;
    await tester.ensureVisible(header);
    await tester.pumpAndSettle();
    await tester.tap(header);
    await tester.pumpAndSettle();
  }

  testWidgets('只给能力位、不给帧名时仍然可管理（2026-12-11 真机回归）', (tester) async {
    // 桥 2.27.0 的 hello 里 `workspace-manage-v1` 是**能力位**，不在 `frames` 帧名表里。
    // 早先这里用 `hasFrame` 判，真机上四个工作区全是只读、没有按钮。
    final gw = _FakeGateway()
      ..supportedFrames = const <String>[]
      ..capabilities = <String>[workspaceManageCapability];
    await pump(tester, gw);
    expect(find.text('手机工作区'), findsOneWidget);
    expect(
      find.widgetWithIcon(IconButton, Icons.delete_outline),
      findsOneWidget,
    );
    expect(
      find.widgetWithIcon(IconButton, Icons.edit_outlined),
      findsOneWidget,
    );
  });

  testWidgets('列出工作区，未连接时说明连接后才有', (tester) async {
    await pump(tester, null);
    expect(find.text('工作区'), findsWidgets);
    expect(find.text('未连接'), findsWidgets);
  });

  testWidgets('注销要先确认，取消则不发 workspace-delete', (tester) async {
    final gw = _FakeGateway()
      ..supportedFrames = <String>[workspaceManageCapability]
      ..capabilities = <String>[workspaceManageCapability];
    await pump(tester, gw);
    expect(find.text('手机工作区'), findsOneWidget);

    await tester.ensureVisible(find.byTooltip('注销'));
    await tester.pumpAndSettle();
    // 必须直接拿 IconButton 的 onPressed：Tooltip 包着它，tap 会先弹提示而非点按钮。
    tester
        .widget<IconButton>(
          find.widgetWithIcon(IconButton, Icons.delete_outline),
        )
        .onPressed!();
    await tester.pumpAndSettle();

    // 确认框必须把「不动磁盘」讲清楚——这是这条功能的安全边界。
    expect(find.textContaining('磁盘上的目录和文件不会删除'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      gw.calls.where((c) => c.key == 'workspace-delete'),
      isEmpty,
      reason: '取消后不许发删除帧',
    );
  });

  testWidgets('确认注销后行消失并发出 workspace-delete', (tester) async {
    final gw = _FakeGateway()
      ..supportedFrames = <String>[workspaceManageCapability]
      ..capabilities = <String>[workspaceManageCapability];
    await pump(tester, gw);

    await tester.ensureVisible(find.byTooltip('注销'));
    await tester.pumpAndSettle();
    // 必须直接拿 IconButton 的 onPressed：Tooltip 包着它，tap 会先弹提示而非点按钮。
    tester
        .widget<IconButton>(
          find.widgetWithIcon(IconButton, Icons.delete_outline),
        )
        .onPressed!();
    await tester.pumpAndSettle();
    // 对话框里的确认按钮：同样直接调 onPressed，绕开 Tooltip 与命中测试。
    tester
        .widget<FilledButton>(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.widgetWithText(FilledButton, '注销'),
          ),
        )
        .onPressed!();
    await tester.pumpAndSettle();

    final deletes = gw.calls.where((c) => c.key == 'workspace-delete');
    expect(deletes, hasLength(1));
    expect(deletes.first.value['workspaceId'], 'ws-1');
    expect(find.text('手机工作区'), findsNothing);
    gw.dispose();
  });

  testWidgets('老桥没有 workspace-manage-v1 时不给改名/注销按钮', (tester) async {
    final gw = _FakeGateway()
      ..supportedFrames = const <String>[]
      ..capabilities = const <String>[];
    await pump(tester, gw);

    expect(find.text('手机工作区'), findsOneWidget);
    expect(find.byTooltip('注销'), findsNothing);
    expect(find.byTooltip('重命名'), findsNothing);
    gw.dispose();
  });
}
