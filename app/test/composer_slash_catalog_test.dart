// 斜杠面板跟随 `kernel-endpoints` 目录晚到的回归测试。
//
// 真机现象（2026-12-28 鸿蒙 /skill 加载不出）：hello 之后目录帧异步到达；
// 用户先输入 `/` 时面板缓存了一份「无技能」清单，目录到达后若不清缓存重拉，
// 技能行永远不会出现。桥侧 `skills/list` 和 `kernel-call-v1` 其实都正常。
import 'package:dshchat/bridge/capabilities.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/composer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _SlashGateway extends GatewayClient {
  _SlashGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final List<({String type, Map<String, dynamic> payload})> requests = [];
  final Map<String, Map<String, dynamic>> replies = {};

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    requests.add((type: type, payload: Map<String, dynamic>.from(payload)));
    return replies[type] ?? const <String, dynamic>{};
  }

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) => request(type, payload);

  @override
  bool sendRawFrame(Map<String, dynamic> frame) {
    requests.add((type: frame['type'] as String, payload: frame));
    // 模拟桥回一帧 kernel-call-result（callId 原样带回）。
    if (frame['type'] == 'kernel-call') {
      debugIngestFrame({
        'kind': 'kernel-call-result',
        'data': {
          'callId': frame['callId'],
          'ok': true,
          'value': {
            'skills': [
              {'name': 'dsh-doc', 'description': 'DSH docs skill'},
            ],
          },
        },
      });
    }
    return true;
  }
}

Widget _app(Composer composer) =>
    MaterialApp(home: Scaffold(body: composer));

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pump();
}

const _skillsCatalog = KernelEndpoint(
  endpoint: 'skills/list',
  scope: 'chat.read',
  summary: 'List skills',
  wires: ['request'],
);

void main() {
  testWidgets('目录晚到时已打开的 / 面板会重拉并出现技能行', (tester) async {
    final gw = _SlashGateway()
      ..capabilities = [DsCapabilities.commands, 'kernel-call-v1']
      ..supportedFrames = ['commands', 'kernel-call'];
    gw.replies['commands'] = <String, dynamic>{
      'sessionId': 's1',
      'commands': <Map<String, dynamic>>[],
      'builtinTokens': <String, dynamic>{},
    };

    await tester.pumpWidget(
      _app(
        Composer(
          colors: const DsColors(false),
          onSend: (_) {},
          onSendWithImages: (_, _) {},
          onCancel: () {},
          onCommand: (_) {},
          sessionId: 's1',
          gateway: gw,
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField), '/');
    await _settle(tester);

    expect(find.textContaining('dsh-doc'), findsNothing);
    expect(gw.requests.where((r) => r.type == 'kernel-call'), isEmpty);

    // 桥在 hello 之后推来 kernel-endpoints：目录一变，面板必须重拉技能。
    gw.debugSetKernelCatalog(const [_skillsCatalog]);
    await _settle(tester);

    final calls = gw.requests.where((r) => r.type == 'kernel-call').toList();
    expect(calls, hasLength(1));
    expect(calls.single.payload['endpoint'], 'skills/list');
    expect(find.textContaining('dsh-doc'), findsOneWidget);
  });
}
