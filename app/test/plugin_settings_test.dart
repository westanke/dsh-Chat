/// 插件设置命名空间与旧帧兜底的回归。
///
/// 三件事要钉住：
/// 1. 编辑器的 diff 只发顶层 `set`/`unset`，超过桥的 32 条上限前就报错；
/// 2. 可写命名空间的口径与桥白名单一致（`ui-*` / `*locale`）；
/// 3. 新帧缺席时，开关能退回旧帧 `plugin-settings`，且**只有帧缺席才降级**
///    （别把权限错吞了）；已删除的 `GET /api/v1/settings/plugins` 不再兜底。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/plugin_center.dart';
import 'package:dshchat/bridge/settings_namespaces.dart';
import 'package:flutter_test/flutter_test.dart';

/// 只回帧请求的假网关（这两条兜底都在帧/端点层之上）。
class _FakeGateway extends GatewayClient {
  _FakeGateway(this._handler) : super(baseUrl: 'http://127.0.0.1:3090');

  final Future<Map<String, dynamic>> Function(
    String type,
    Map<String, dynamic> payload,
  )
  _handler;
  final List<String> frames = <String>[];

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) {
    frames.add(type);
    return _handler(type, payload);
  }
}

Map<String, dynamic> _change({bool enabled = true}) => <String, dynamic>{
  'ok': true,
  'value': <String, dynamic>{
    'application': 'applied',
    'enabled': enabled,
    'changed': true,
  },
};

void main() {
  group('settingsNamespaceDiff', () {
    test('新增 / 改值 / 删除分别变成 set 与 unset，未变的键不发操作', () {
      final ops = settingsNamespaceDiff(
        <String, dynamic>{'a': 1, 'b': 'x', 'c': true},
        <String, dynamic>{'a': 1, 'b': 'y', 'd': <String, dynamic>{'n': 2}},
      );
      expect(ops.map((op) => '${op.op}:${op.path.join('.')}'), <String>[
        'set:b',
        'unset:c',
        'set:d',
      ]);
      expect(ops[0].value, 'y');
      expect(ops[1].value, isNull);
      expect(ops[2].value, <String, dynamic>{'n': 2});
    });

    test('嵌套对象按整体比较（顶层路径 + 整个值）', () {
      final ops = settingsNamespaceDiff(
        <String, dynamic>{
          'theme': <String, dynamic>{'mode': 'light'},
        },
        <String, dynamic>{
          'theme': <String, dynamic>{'mode': 'dark'},
        },
      );
      expect(ops, hasLength(1));
      expect(ops.single.path, <String>['theme']);
      expect(ops.single.value, <String, dynamic>{'mode': 'dark'});
    });

    test('没有改动时返回空表', () {
      expect(
        settingsNamespaceDiff(
          <String, dynamic>{'a': 1},
          <String, dynamic>{'a': 1},
        ),
        isEmpty,
      );
    });

    test('超过桥的 32 条上限时先抛 BAD_REQUEST，不发请求', () {
      final before = <String, dynamic>{
        for (var i = 0; i < 40; i++) 'k$i': i,
      };
      expect(
        () => settingsNamespaceDiff(before, <String, dynamic>{}),
        throwsA(
          isA<RequestException>().having(
            (e) => e.code,
            'code',
            'BAD_REQUEST',
          ),
        ),
      );
    });
  });

  group('SettingsNamespacesView', () {
    test('只留 ui-* 与 *locale 且可写的命名空间，按名字排序', () {
      final view = SettingsNamespacesView.fromJson(<String, dynamic>{
        'writable': true,
        'namespaces': <Object?>[
          <String, dynamic>{
            'ns': 'ui-zzz',
            'revision': 3,
            'writable': true,
            'value': <String, dynamic>{'a': 1},
          },
          <String, dynamic>{
            'ns': 'plugin-foo',
            'revision': 1,
            'writable': true,
            'value': <String, dynamic>{},
          },
          <String, dynamic>{
            'ns': 'ui-aaa',
            'revision': 2,
            'writable': false,
            'value': <String, dynamic>{},
            'reason': <String, dynamic>{'code': 'readonly'},
          },
          <String, dynamic>{
            'ns': 'app-locale',
            'revision': 9,
            'writable': true,
            'value': <String, dynamic>{'language': 'zh'},
          },
        ],
      });
      expect(view.editable.map((e) => e.ns), <String>['app-locale', 'ui-zzz']);
      expect(view.editable.first.revision, 9);
      expect(view.editable.last.valueMap, <String, dynamic>{'a': 1});
    });

    test('不可写原因可以是 string 或 {code,message}，都转成可展示文本', () {
      final view = SettingsNamespacesView.fromJson(<String, dynamic>{
        'writable': false,
        'namespaces': <Object?>[
          <String, dynamic>{
            'ns': 'ui-x',
            'revision': 0,
            'writable': false,
            'reason': <String, dynamic>{'message': '由宿主管理'},
          },
        ],
      });
      expect(view.editable, isEmpty);
      expect(view.namespaces.single.reason, '由宿主管理');
    });
  });

  group('PluginCenter 旧通道兜底', () {
    test('新帧缺席（UNKNOWN_TYPE）时开关退回旧帧 plugin-settings', () async {
      final gateway = _FakeGateway((type, payload) async {
        if (type == 'plugin-bundle-set-enabled') {
          throw RequestException('UNKNOWN_TYPE', 'unsupported frame');
        }
        if (type == 'plugin-settings') return _change(enabled: false);
        throw StateError('unexpected frame $type');
      })
        ..capabilities = const <String>['plugin-management-v1'];

      final center = PluginCenter(
        gateway,
        kernelAvailableOverride: true,
      );
      final enabled = await center.setPluginEnabled('katex', false);
      expect(enabled, isFalse);
      expect(gateway.frames, <String>[
        'plugin-bundle-set-enabled',
        'plugin-settings',
      ]);
    });

    test('权限错误不降级：FORBIDDEN_SCOPE 原样抛出，不碰旧帧', () async {
      final gateway = _FakeGateway((type, payload) async {
        throw RequestException('FORBIDDEN_SCOPE', 'no settings.write');
      })..capabilities = const <String>['plugin-management-v1'];

      final center = PluginCenter(
        gateway,
        kernelAvailableOverride: true,
      );
      await expectLater(
        center.setPluginEnabled('katex', true),
        throwsA(
          isA<RequestException>().having(
            (e) => e.code,
            'code',
            'FORBIDDEN_SCOPE',
          ),
        ),
      );
      expect(gateway.frames, <String>['plugin-bundle-set-enabled']);
    });

    test('plugin-catalog 帧缺席不再退回已删 REST 清单', () async {
      final gateway = _FakeGateway((type, payload) async {
        if (type == 'plugin-catalog') {
          throw RequestException('NOT_IMPLEMENTED', 'catalog not available');
        }
        throw StateError('unexpected frame $type');
      })
        ..capabilities = const <String>[
          'plugin-management-v1',
          'plugin-inventory-v1',
        ];

      final center = PluginCenter(gateway, kernelAvailableOverride: true);
      await expectLater(
        center.listPlugins(),
        throwsA(isA<RequestException>().having((e) => e.code, 'code', 'NOT_IMPLEMENTED')),
      );
    });

    test('旧帧路径的开关结果同样按 failed/cancelled 判据抛错', () async {
      final gateway = _FakeGateway((type, payload) async {
        if (type == 'plugin-bundle-set-enabled') {
          throw RequestException('NOT_IMPLEMENTED', 'unsupported frame');
        }
        return <String, dynamic>{
          'ok': true,
          'value': <String, dynamic>{
            'application': 'failed',
            'error': <String, dynamic>{'code': 'BUILD_FAILED'},
          },
        };
      })..capabilities = const <String>['plugin-management-v1'];

      final center = PluginCenter(
        gateway,
        kernelAvailableOverride: true,
      );
      await expectLater(
        center.setPluginEnabled('katex', true),
        throwsA(
          isA<RequestException>().having(
            (e) => e.code,
            'code',
            'PLUGIN_APPLY_FAILED',
          ),
        ),
      );
    });
  });
}
