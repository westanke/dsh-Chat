/// roots/resolve 的 404 错误码分流回归（2026-12-24）。
///
/// 桥在响应体 `error.code` 里区分 `PATH_NOT_FOUND` 与 `PATH_OUTSIDE_ROOTS`，
/// 客户端此前只看 HTTP 404，把「文件已被删」误报成「文件不在授权目录内」。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:dshchat/bridge/gateway.dart';

GatewayClient _gateway() => GatewayClient(baseUrl: 'http://127.0.0.1:3090')
  ..token = 'test-token';

http.Client _client(String body) => MockClient((req) async {
  expect(req.url.path, '/api/v1/roots/resolve');
  return http.Response(body, 404);
});

void main() {
  test('bridgeRestErrorCode：从桥错误响应体取 code，非法体返回 null', () {
    expect(
      bridgeRestErrorCode(
        '{"error":{"code":"PATH_NOT_FOUND","message":"...","requestId":"r"}}',
      ),
      'PATH_NOT_FOUND',
    );
    expect(bridgeRestErrorCode('{"error":{}}'), isNull);
    expect(bridgeRestErrorCode('not json'), isNull);
    expect(bridgeRestErrorCode('[]'), isNull);
  });

  test('PATH_NOT_FOUND → 文件不存在或已被移走', () async {
    final client = _client(
      '{"error":{"code":"PATH_NOT_FOUND","message":"not found"}}',
    );
    await expectLater(
      gatewayResolvePath(_gateway(), '/media/w/gone.md', client: client),
      throwsA(
        isA<RequestException>()
            .having((e) => e.code, 'code', 'FILE_NOT_FOUND')
            .having((e) => e.message, 'message', '文件不存在或已被移走'),
      ),
    );
    client.close();
  });

  test('PATH_OUTSIDE_ROOTS → 文件不在当前工作区范围内', () async {
    final client = _client(
      '{"error":{"code":"PATH_OUTSIDE_ROOTS","message":"outside"}}',
    );
    await expectLater(
      gatewayResolvePath(_gateway(), '/other/x.md', client: client),
      throwsA(
        isA<RequestException>()
            .having((e) => e.code, 'code', 'FILE_OUTSIDE_ROOTS')
            .having((e) => e.message, 'message', '文件不在当前工作区范围内'),
      ),
    );
    client.close();
  });

  test('404 但无 code（老桥/代理）→ 中性兜底，不再提授权目录', () async {
    final client = _client('{}');
    await expectLater(
      gatewayResolvePath(_gateway(), '/media/w/x.md', client: client),
      throwsA(
        isA<RequestException>()
            .having((e) => e.code, 'code', 'FILE_404')
            .having((e) => e.message, 'message', '文件不存在或不在当前工作区'),
      ),
    );
    client.close();
  });
}
