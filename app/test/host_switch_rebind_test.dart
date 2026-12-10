/// 多服务端切换：ChatPage 必须把界面重绑到新的 ChatState 上。
///
/// 真机反馈（2026-12-10）：「切换主机后会话列表空着、后台任务还问旧桥」。
/// 根因是 ChatPage 只在 initState 里挂监听/建任务控制器，widget.state 换了却不重绑。
library;

import 'dart:async';

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_page.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 假网关：把请求记下来，按帧类型回最小可用应答。
class _FakeGateway extends GatewayClient {
  _FakeGateway(this.label, this.sessionTitle)
    : super(baseUrl: 'http://127.0.0.1:1');

  final String label;
  final String sessionTitle;
  final List<String> requests = <String>[];
  final _events = StreamController<GatewayEvent>.broadcast();

  @override
  Stream<GatewayEvent> get events => _events.stream;

  @override
  Stream<GatewayState> get state => const Stream<GatewayState>.empty();

  @override
  bool sendRawFrame(Map<String, dynamic> frame) => true;

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    requests.add(type);
    switch (type) {
      case 'sessions':
        return {
          'sessions': [
            {
              'id': '$label-1',
              'rootId': '',
              'updatedAt': DateTime.now().millisecondsSinceEpoch,
              'running': false,
              'blank': false,
              'title': sessionTitle,
            },
          ],
        };
      case 'workspaces':
        return {'workspaces': <Object?>[], 'pinnedSessionIds': <Object?>[]};
      case 'history':
        return {'events': <dynamic>[], 'hasMore': false};
      default:
        return <String, dynamic>{};
    }
  }

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) => request(type, payload);

  void disposeFake() => _events.close();
}

Widget _app(ChatState state) => MaterialApp(
  home: ChatPage(
    state: state,
    colors: const DsColors(false),
    onOpenSettings: () {},
  ),
);

Future<void> _openDrawer(WidgetTester tester) async {
  final menu = find.byIcon(Icons.menu);
  expect(menu, findsOneWidget);
  await tester.tap(menu);
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('切换主机后：会话清单重新拉取、抽屉显示新桥的会话', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final gwA = _FakeGateway('a', 'A 桥的会话');
    final gwB = _FakeGateway('b', 'B 桥的会话');
    final stateA = ChatState(gwA);
    final stateB = ChatState(gwB);
    addTearDown(() {
      gwA.disposeFake();
      gwB.disposeFake();
    });

    await tester.pumpWidget(_app(stateA));
    await tester.pump(const Duration(milliseconds: 200));
    expect(gwA.requests, contains('sessions'));

    final before = gwB.requests.length;
    // 换主机：同一棵树上把 state 换掉（_replaceConnection 之后就是这样重建的）。
    await tester.pumpWidget(_app(stateB));
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      gwB.requests.skip(before),
      contains('sessions'),
      reason: '新主机没有重新拉会话清单（切换后抽屉会空着）',
    );

    await _openDrawer(tester);
    expect(find.text('B 桥的会话'), findsOneWidget);
    expect(find.text('A 桥的会话'), findsNothing);
  });
}
