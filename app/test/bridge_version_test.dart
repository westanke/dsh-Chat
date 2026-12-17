import 'package:dshchat/bridge/bridge_version.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('bridgeVersionParts', () {
    test('三段解析', () {
      expect(bridgeVersionParts('2.19.0'), [2, 19, 0]);
      expect(bridgeVersionParts('2.19.0+3'), [2, 19, 0]);
    });

    test('缺段补 0', () {
      expect(bridgeVersionParts('2.19'), [2, 19, 0]);
      expect(bridgeVersionParts('3'), [3, 0, 0]);
    });

    test('脏值不炸', () {
      expect(bridgeVersionParts('x.y.z'), [0, 0, 0]);
    });
  });

  group('isBridgeOutdated', () {
    test('已发布更高 → true', () {
      expect(isBridgeOutdated(running: '2.19.0', latest: '2.20.0'), isTrue);
      expect(isBridgeOutdated(running: '2.19.0', latest: '2.19.1'), isTrue);
      expect(isBridgeOutdated(running: '2.9.0', latest: '2.10.0'), isTrue);
    });

    test('相同或更低 → false', () {
      expect(isBridgeOutdated(running: '2.19.0', latest: '2.19.0'), isFalse);
      expect(isBridgeOutdated(running: '2.19.1', latest: '2.19.0'), isFalse);
    });

    test('任一为空 → false（不误报）', () {
      expect(isBridgeOutdated(running: '', latest: '2.19.0'), isFalse);
      expect(isBridgeOutdated(running: '2.19.0', latest: ''), isFalse);
    });
  });

  group('fetchRunningBridgeVersion', () {
    test('读 healthz 的 pluginVersion', () async {
      final client = MockClient((req) async {
        expect(req.url.path, endsWith('/api/v1/healthz'));
        return http.Response(
          '{"ok":true,"version":"v1","pluginVersion":"2.19.0"}',
          200,
        );
      });
      final v = await fetchRunningBridgeVersion(
        'http://127.0.0.1:3090',
        client: client,
      );
      expect(v, '2.19.0');
    });

    test('HTTP 非 200 → null', () async {
      final client = MockClient((_) async => http.Response('nope', 500));
      expect(
        await fetchRunningBridgeVersion('http://x', client: client),
        isNull,
      );
    });

    test('字段缺失 → null', () async {
      final client = MockClient((_) async => http.Response('{"ok":true}', 200));
      expect(
        await fetchRunningBridgeVersion('http://x', client: client),
        isNull,
      );
    });

    test('空地址 → null', () async {
      expect(await fetchRunningBridgeVersion('', client: MockClient((_) async => http.Response('{}', 200))), isNull);
    });
  });

  group('requireBridgeVersion（连接成功判据）', () {
    test('读到版本 → 返回版本号', () async {
      final client = MockClient((_) async => http.Response(
            '{"ok":true,"pluginVersion":"3.0.3"}',
            200,
          ));
      expect(await requireBridgeVersion('http://x', client: client), '3.0.3');
    });

    test('读不到 → 抛带原因的异常（面板据此显示失败原因）', () async {
      final client = MockClient((_) async => http.Response('{"ok":true}', 200));
      expect(
        () => requireBridgeVersion('http://x', client: client),
        throwsA(
          isA<BridgeVersionUnavailableException>().having(
            (e) => e.message,
            'message',
            contains('读不到桥版本'),
          ),
        ),
      );
    });
  });
}
