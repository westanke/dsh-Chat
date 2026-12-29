/// `root-resolve` / `roots-list` 帧路径回归（3.0.x REST 退役后唯一通道）。
///
/// 桥 3.0.0 起删除了 `GET /api/v1/roots` 与 `GET /api/v1/roots/resolve`，改用
/// `/ws/mobile` 帧：`root-resolve {path}` → `root-resolved {rootId,path,kind,…}`，
/// 错误帧 `{kind:'error', data:{code,message,statusCode,requestType}}`；
/// `roots-list {}` → `roots-list {roots:[{id,label,createdAt}]}`。
/// 只有老桥回 `UNKNOWN_TYPE` / `NOT_IMPLEMENTED` 才降级已删除的 REST，
/// 其它错误码（含兜底业务码）一律不回退。
library;

import 'dart:convert';

import 'package:dshchat/bridge/gateway.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 假网关：按 [replies] / [errors] 应答 `request`。
class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:3090') {
    token = 'test-token';
  }

  final List<({String type, Map<String, dynamic> payload})> requests = [];
  final Map<String, Map<String, dynamic> Function(Map<String, dynamic>)>
  replies = {};
  final Map<String, RequestException> errors = {};

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    requests.add((type: type, payload: Map<String, dynamic>.from(payload)));
    final error = errors[type];
    if (error != null) throw error;
    final reply = replies[type];
    if (reply == null) {
      throw RequestException('UNKNOWN_TYPE', 'unknown frame $type');
    }
    return reply(payload);
  }

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) => request(type, payload);
}

http.Client _restClient(String body, {int status = 404}) =>
    MockClient((req) async {
      expect(req.url.path, '/api/v1/roots/resolve');
      return http.Response(body, status);
    });

/// 在 `runWithClient` 区内跑，让 `_gatewayResolvePathRest` 内部的
/// `http.Client()` 命中 [client]（老桥 REST 降级路径）。
Future<T> _withClient<T>(http.Client client, Future<T> Function() body) =>
    http.runWithClient(body, () => client);

void main() {
  group('root-resolve 帧', () {
    test('kind==file → 解析 ResolvedFile（size/modifiedAt/contentType）', () async {
      final gw = _FakeGateway();
      gw.replies['root-resolve'] = (payload) => <String, dynamic>{
        'rootId': 'root-1',
        'path': payload['path'],
        'kind': 'file',
        'size': 12,
        'modifiedAt': 1700000000000,
        'contentType': 'text/markdown',
      };
      final r = await gatewayResolvePath(gw, 'notes.md');
      expect(gw.requests.single.type, 'root-resolve');
      expect(gw.requests.single.payload, {'path': 'notes.md'});
      expect(r.rootId, 'root-1');
      expect(r.path, 'notes.md');
      expect(r.size, 12);
      expect(r.modifiedAt, 1700000000000);
      expect(r.contentType, 'text/markdown');
    });

    test('kind!=file（目录等）→ NOT_FILE，保留原 L10n 文案', () async {
      final gw = _FakeGateway();
      gw.replies['root-resolve'] = (_) => <String, dynamic>{
        'rootId': 'root-1',
        'path': 'docs',
        'kind': 'directory',
        'size': null,
        'modifiedAt': null,
        'contentType': null,
      };
      await expectLater(
        gatewayResolvePath(gw, '/w/docs'),
        throwsA(
          isA<RequestException>()
              .having((e) => e.code, 'code', 'NOT_FILE')
              .having((e) => e.message, 'message', '目标不是文件'),
        ),
      );
    });

    test('PATH_NOT_FOUND → FILE_NOT_FOUND + 文件不存在或已被移走', () async {
      final gw = _FakeGateway();
      gw.errors['root-resolve'] = RequestException(
        'PATH_NOT_FOUND',
        'not found',
        statusCode: 404,
      );
      await expectLater(
        gatewayResolvePath(gw, '/media/w/gone.md'),
        throwsA(
          isA<RequestException>()
              .having((e) => e.code, 'code', 'FILE_NOT_FOUND')
              .having((e) => e.message, 'message', '文件不存在或已被移走'),
        ),
      );
      // 业务错误不回退 REST。
      expect(gw.requests.map((r) => r.type), ['root-resolve']);
    });

    test('PATH_OUTSIDE_ROOTS → FILE_OUTSIDE_ROOTS + 文件不在当前工作区范围内', () async {
      final gw = _FakeGateway();
      gw.errors['root-resolve'] = RequestException(
        'PATH_OUTSIDE_ROOTS',
        'outside',
        statusCode: 404,
      );
      await expectLater(
        gatewayResolvePath(gw, '/other/x.md'),
        throwsA(
          isA<RequestException>()
              .having((e) => e.code, 'code', 'FILE_OUTSIDE_ROOTS')
              .having((e) => e.message, 'message', '文件不在当前工作区范围内'),
        ),
      );
      expect(gw.requests.map((r) => r.type), ['root-resolve']);
    });

    test('其它错误码（如 PATH_NOT_ABSOLUTE）原样抛出，不回退 REST', () async {
      final gw = _FakeGateway();
      gw.errors['root-resolve'] = RequestException(
        'PATH_NOT_ABSOLUTE',
        'path must be an absolute path.',
        statusCode: 400,
      );
      await expectLater(
        gatewayResolvePath(gw, 'rel.md'),
        throwsA(
          isA<RequestException>().having(
            (e) => e.code,
            'code',
            'PATH_NOT_ABSOLUTE',
          ),
        ),
      );
      expect(gw.requests.map((r) => r.type), ['root-resolve']);
    });

    test('UNKNOWN_TYPE（老桥）→ 回退 REST，404 code 分流仍生效', () async {
      final gw = _FakeGateway();
      gw.errors['root-resolve'] = RequestException('UNKNOWN_TYPE', '老桥');
      final client = _restClient(
        '{"error":{"code":"PATH_OUTSIDE_ROOTS","message":"outside"}}',
      );
      await expectLater(
        _withClient(
          client,
          () => gatewayResolvePath(gw, '/other/x.md'),
        ),
        throwsA(
          isA<RequestException>()
              .having((e) => e.code, 'code', 'FILE_OUTSIDE_ROOTS')
              .having((e) => e.message, 'message', '文件不在当前工作区范围内'),
        ),
      );
      client.close();
    });

    test('NOT_IMPLEMENTED（老桥）→ 回退 REST，404 无 code 中性兜底', () async {
      final gw = _FakeGateway();
      gw.errors['root-resolve'] = RequestException('NOT_IMPLEMENTED', '老桥');
      final client = _restClient('{}');
      await expectLater(
        _withClient(
          client,
          () => gatewayResolvePath(gw, '/media/w/x.md'),
        ),
        throwsA(
          isA<RequestException>()
              .having((e) => e.code, 'code', 'FILE_404')
              .having((e) => e.message, 'message', '文件不存在或不在当前工作区'),
        ),
      );
      client.close();
    });
  });

  group('roots-list 帧', () {
    test('正常返回 roots 列表（只取 id/label）', () async {
      final gw = _FakeGateway();
      gw.replies['roots-list'] = (_) => <String, dynamic>{
        'roots': <dynamic>[
          {'id': 'r1', 'label': '工作区', 'createdAt': 1},
          {'id': 'r2', 'label': '笔记'},
        ],
      };
      final roots = await gatewayListRoots(gw);
      expect(gw.requests.single.type, 'roots-list');
      expect(roots.map((r) => r.id), ['r1', 'r2']);
      expect(roots.map((r) => r.label), ['工作区', '笔记']);
    });

    test('roots 非 List → BAD_REPLY', () async {
      final gw = _FakeGateway();
      gw.replies['roots-list'] = (_) => <String, dynamic>{'roots': 'oops'};
      await expectLater(
        gatewayListRoots(gw),
        throwsA(
          isA<RequestException>().having((e) => e.code, 'code', 'BAD_REPLY'),
        ),
      );
    });

    test('UNKNOWN_TYPE（老桥）→ 回退 REST GET /api/v1/roots', () async {
      final gw = _FakeGateway();
      gw.errors['roots-list'] = RequestException('UNKNOWN_TYPE', '老桥');
      final client = MockClient((req) async {
        expect(req.url.path, '/api/v1/roots');
        return http.Response.bytes(
          utf8.encode('{"items":[{"id":"r1","label":"工作区"}]}'),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final roots = await _withClient(client, () => gatewayListRoots(gw));
      expect(roots.single.id, 'r1');
      expect(roots.single.label, '工作区');
      client.close();
    });
  });

  group('bridgeRestErrorCode', () {
    test('从桥错误响应体取 code，非法体返回 null', () {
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
  });
}
