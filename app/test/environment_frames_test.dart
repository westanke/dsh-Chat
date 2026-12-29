/// 0.4.0 多目录环境帧消费回归（能力位 workspace-environments-v1）。
library;

import 'package:dshchat/bridge/environment_frames.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeGateway extends GatewayClient {
  _FakeGateway(this._handler, {List<String> capabilities = const <String>[]})
      : envCapabilities = capabilities,
        super(baseUrl: 'http://127.0.0.1:3090');

  final Future<Map<String, dynamic>> Function(String, Map<String, dynamic>) _handler;
  final List<String> envCapabilities;

  @override
  List<String> get capabilities => envCapabilities;
  @override
  List<String> get supportedFrames => const <String>[
        'environment-view',
        'environment-set',
        'environment-check',
      ];

  @override
  Future<Map<String, dynamic>> request(String type, Map<String, dynamic> payload) =>
      _handler(type, payload);
}

void main() {
  test('能力位或帧缺席时三帧均拒绝，不发请求', () {
    final gw = _FakeGateway((_, _) async => throw StateError('不应发帧'));
    final frames = DsEnvironmentFrames(gw);
    expect(frames.supported, isFalse);
    expect(() => frames.view(), throwsA(isA<RequestException>()));
    expect(() => frames.set('env-1', const [DsEnvironmentResource(kind: 'dir', path: '/a')]),
        throwsA(isA<RequestException>()));
    expect(() => frames.check(const []), throwsA(isA<RequestException>()));
  });

  test('view 解析默认环境与环境列表，主目录取首项', () async {
    final gw = _FakeGateway((type, payload) async {
      expect(type, 'environment-view');
      expect(payload, isEmpty);
      return <String, dynamic>{
        'ok': true,
        'value': <String, dynamic>{
          'defaultEnvironmentId': 'env-1',
          'environments': <Object?>[
            <String, dynamic>{
              'environmentId': 'env-1',
              'resources': <Object?>[
                <String, dynamic>{'kind': 'dir', 'path': '/workspace/main'},
                <String, dynamic>{'kind': 'dir', 'path': '/workspace/lib'},
              ],
            },
          ],
        },
      };
    }, capabilities: const ['workspace-environments-v1']);
    final view = await DsEnvironmentFrames(gw).view();
    expect(view.defaultEnvironmentId, 'env-1');
    expect(view.environments.single.mainDirectory, '/workspace/main');
    expect(view.environments.single.resources.length, 2);
  });

  test('set 打包 resources 并返回更新后的环境', () async {
    final gw = _FakeGateway((type, payload) async {
      expect(type, 'environment-set');
      expect(payload['environmentId'], 'env-1');
      expect(payload['resources'], [
        {'kind': 'dir', 'path': '/workspace/main'},
      ]);
      return <String, dynamic>{
        'ok': true,
        'value': <String, dynamic>{
          'environment': <String, dynamic>{
            'environmentId': 'env-1',
            'resources': <Object?>[
              <String, dynamic>{'kind': 'dir', 'path': '/workspace/main'},
            ],
          },
        },
      };
    }, capabilities: const ['workspace-environments-v1']);
    final env = await DsEnvironmentFrames(gw).set('env-1', const [
      DsEnvironmentResource(kind: 'dir', path: '/workspace/main'),
    ]);
    expect(env.environmentId, 'env-1');
    expect(env.mainDirectory, '/workspace/main');
  });

  test('check 解析 unavailable；桥侧越界错误原样透出 code', () async {
    final gw = _FakeGateway((type, payload) async {
      if (type == 'environment-check') {
        expect(payload['resources'], [
          {'kind': 'dir', 'path': '/etc'},
        ]);
        return <String, dynamic>{
          'ok': true,
          'value': <String, dynamic>{
            'unavailable': <Object?>[
              <String, dynamic>{'kind': 'dir', 'path': '/etc'},
            ],
          },
        };
      }
      return <String, dynamic>{
        'ok': false,
        'error': <String, dynamic>{'code': 'WORKSPACE_OUTSIDE_ROOT', 'message': 'outside roots'},
      };
    }, capabilities: const ['workspace-environments-v1']);
    final frames = DsEnvironmentFrames(gw);
    final unavailable = await frames.check(const [DsEnvironmentResource(kind: 'dir', path: '/etc')]);
    expect(unavailable.single.path, '/etc');
    await expectLater(
      frames.set('env-1', const [DsEnvironmentResource(kind: 'dir', path: '/etc')]),
      throwsA(isA<RequestException>().having((e) => e.code, 'code', 'WORKSPACE_OUTSIDE_ROOT')),
    );
  });
}
