/// 插件管理面板的回归：内核参数、容错解析、中文错误与开关回写。
///
/// 内核调用在 SDK 里是 extension，不能被 `@override`；所以 fake 在自己身上
/// 定义同名 `kernelCall`，再把 tear-off 注入 [PluginCenter]。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/plugin_center.dart';
import 'package:dshchat/bridge/plugin_models.dart' show PluginApplication;
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/plugins_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _Handler = Future<KernelCallResult> Function(
  String endpoint,
  Map<String, dynamic>? args,
);

class _FakeGateway extends GatewayClient {
  _FakeGateway(this._handler) : super(baseUrl: 'http://127.0.0.1:3090');

  final _Handler _handler;
  final List<_Call> calls = <_Call>[];

  /// 帧请求的替身：安装主链的测试从这里注入应答。
  Future<Map<String, dynamic>> Function(
    String type,
    Map<String, dynamic> payload,
  )? onRequest;

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) {
    final handler = onRequest;
    if (handler == null) return super.request(type, payload);
    return handler(type, payload);
  }

  Future<KernelCallResult> kernelCall(
    String endpoint,
    Map<String, dynamic>? args,
  ) {
    calls.add(_Call(endpoint, args));
    return _handler(endpoint, args);
  }
}

class _Call {
  const _Call(this.endpoint, this.args);

  final String endpoint;
  final Map<String, dynamic>? args;
}

/// 一次帧请求（安装主链只走帧，见 issue #10）。
class _FrameCall {
  const _FrameCall(this.type, this.payload);

  final String type;
  final Map<String, dynamic> payload;
}

PluginCenter _center(_FakeGateway gateway, {bool available = true}) {
  return PluginCenter(
    gateway,
    kernelCall: gateway.kernelCall,
    kernelAvailableOverride: available,
  );
}

Future<void> _pumpPanel(
  WidgetTester tester,
  PluginCenter center,
) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:3090'));
  addTearDown(state.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PluginsPanel(
            state: state,
            colors: const DsColors(false),
            center: center,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('PluginCenter', () {
    test('listPlugins 解析裸数组，兼容 id / 本地化 meta / 字符串布尔', () async {
      final gateway = _FakeGateway((endpoint, args) async {
        expect(endpoint, PluginCenter.listBundlesEndpoint);
        expect(args, isNull);
        return KernelCallResult.ok(<Object?>[
          <String, dynamic>{
            'name': 'katex',
            'version': '1.2.0',
            'enabled': true,
            'meta': <String, dynamic>{
              'title': <String, String>{'en': 'KaTeX', 'zh-cn': '公式渲染'},
              'description': <String, String>{
                'en': 'math',
                'zh-cn': '数学公式',
              },
            },
            'rows': <Object?>[
              <String, dynamic>{'rowId': 'main', 'moduleName': 'katex'},
            ],
            'permissions': <String>['fs.read'],
          },
          <String, dynamic>{
            'id': 'legacy',
            'title': '旧插件',
            'enabled': 'false',
          },
        ]);
      });

      final bundles = await _center(gateway).listPlugins();

      expect(bundles, hasLength(2));
      expect(bundles.first.id, 'katex');
      expect(bundles.first.displayTitle, '公式渲染');
      expect(bundles.first.description, '数学公式');
      expect(bundles.first.version, '1.2.0');
      expect(bundles.first.enabled, isTrue);
      expect(bundles.first.entries.single.label, 'katex');
      expect(bundles.first.permissions, <String>['fs.read']);

      expect(bundles.last.id, 'legacy');
      expect(bundles.last.displayTitle, '旧插件');
      expect(bundles.last.enabled, isFalse);
      expect(bundles.last.description, isEmpty);
    });

    test('listPlugins 兼容 bundles / items 包装', () async {
      Future<List<PluginBundle>> load(String key) {
        final gateway = _FakeGateway((endpoint, args) async {
          return KernelCallResult.ok(<String, dynamic>{
            key: <Object?>[
              <String, dynamic>{'name': key, 'enabled': true},
            ],
          });
        });
        return _center(gateway).listPlugins();
      }

      expect((await load('bundles')).single.id, 'bundles');
      expect((await load('items')).single.id, 'items');
    });

    test('pluginDetail 发 name + language，并解析 found 文档', () async {
      final gateway = _FakeGateway((endpoint, args) async {
        expect(endpoint, PluginCenter.readBundleDetailEndpoint);
        expect(args, <String, dynamic>{
          'name': 'katex',
          'language': 'zh-CN',
        });
        return KernelCallResult.ok(<String, dynamic>{
          'status': 'found',
          'origin': 'readme',
          'path': '/plugins/katex/README.md',
          'markdown': '# KaTeX\n\n公式渲染。',
        });
      });

      final detail = await _center(gateway).pluginDetail('katex');

      expect(detail.found, isTrue);
      expect(detail.origin, 'readme');
      expect(detail.path, '/plugins/katex/README.md');
      expect(detail.markdown, contains('KaTeX'));
    });

    test('pluginDetail 的 status=none 不抛错，返回 found=false', () async {
      final gateway = _FakeGateway((endpoint, args) async {
        return KernelCallResult.ok(<String, dynamic>{'status': 'none'});
      });

      final detail = await _center(gateway).pluginDetail('quiet');

      expect(detail.found, isFalse);
      expect(detail.hasMarkdown, isFalse);
    });

    test('setPluginEnabled 发 name + enabled，并按 ChangeResult 回写状态', () async {
      final gateway = _FakeGateway((endpoint, args) async {
        expect(endpoint, PluginCenter.setBundleEnabledEndpoint);
        expect(args, <String, dynamic>{'name': 'katex', 'enabled': false});
        return KernelCallResult.ok(<String, dynamic>{
          'changed': true,
          'application': 'applied',
          'stage': 'enable',
          'target': 'katex',
          'enabled': false,
        });
      });

      final effective = await _center(gateway).setPluginEnabled('katex', false);

      expect(effective, isFalse);
    });

    test('开关帧失败（主机拒权）转中文错误并保留 code', () async {
      final gateway = _FakeGateway((endpoint, args) async {
        return KernelCallResult.failed(
          'gateway/access-denied',
          'scope settings.write is required',
        );
      });

      await expectLater(
        _center(gateway).setPluginEnabled('katex', true),
        throwsA(
          isA<RequestException>()
              .having((error) => error.code, 'code', 'gateway/access-denied')
              .having(
                (error) => error.message,
                'message',
                contains('没有授权'),
              ),
        ),
      );
    });

    test('列表参数不匹配转中文错误', () async {
      final gateway = _FakeGateway((endpoint, args) async {
        return KernelCallResult.failed(
          'gateway/arguments-invalid',
          'args fields do not match the descriptor',
        );
      });

      await expectLater(
        _center(gateway).listPlugins(),
        throwsA(
          isA<RequestException>().having(
            (error) => error.message,
            'message',
            allOf(contains('插件管理'), contains('参数')),
          ),
        ),
      );
    });

    test('能力缺失时 available=false 且调用抛「不支持插件管理」', () async {
      final gateway = _FakeGateway((endpoint, args) async {
        fail('能力缺失时不应发内核帧');
      });
      final center = _center(gateway, available: false);

      expect(center.available, isFalse);
      await expectLater(
        center.listPlugins(),
        throwsA(
          isA<RequestException>()
              .having((error) => error.code, 'code', 'NOT_SUPPORTED')
              .having(
                (error) => error.message,
                'message',
                '当前连接不支持插件管理',
              ),
        ),
      );
      expect(gateway.calls, isEmpty);
    });

    test('能力位 + 端点目录都齐才 available', () {
      final gateway = _FakeGateway((endpoint, args) async {
        return KernelCallResult.ok(const <Object?>[]);
      });
      final center = PluginCenter(gateway);

      expect(center.available, isFalse);
      gateway.capabilities = <String>['kernel-call-v1'];
      expect(center.available, isFalse, reason: '只有能力位、没有端点目录不算可用');
      gateway.debugSetKernelCatalog(<KernelEndpoint>[
        const KernelEndpoint(
          endpoint: PluginCenter.listBundlesEndpoint,
          scope: 'settings.read',
          summary: 'List installed plugin bundles.',
        ),
      ]);
      expect(center.available, isTrue);
    });
  });

  group('PluginsPanel', () {
    testWidgets('列表显示名称/版本/说明，点开关走 setBundleEnabled 并本地回写', (
      tester,
    ) async {
      final gateway = _FakeGateway((endpoint, args) async {
        if (endpoint == PluginCenter.listBundlesEndpoint) {
          return KernelCallResult.ok(<Object?>[
            <String, dynamic>{
              'name': 'katex',
              'title': '公式渲染',
              'version': '1.2.0',
              'description': '数学公式',
              'enabled': true,
            },
          ]);
        }
        expect(endpoint, PluginCenter.setBundleEnabledEndpoint);
        expect(args, <String, dynamic>{'name': 'katex', 'enabled': false});
        return KernelCallResult.ok(<String, dynamic>{
          'changed': true,
          'application': 'applied',
          'enabled': false,
        });
      });

      await _pumpPanel(tester, _center(gateway));

      expect(find.text('公式渲染'), findsOneWidget);
      expect(find.text('v1.2.0'), findsOneWidget);
      expect(find.text('数学公式'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      expect(gateway.calls.last.endpoint, PluginCenter.setBundleEnabledEndpoint);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    });

    testWidgets('点行开详情 sheet，展示版本/说明/入口/权限与说明文档', (
      tester,
    ) async {
      final gateway = _FakeGateway((endpoint, args) async {
        if (endpoint == PluginCenter.listBundlesEndpoint) {
          return KernelCallResult.ok(<Object?>[
            <String, dynamic>{
              'name': 'katex',
              'title': '公式渲染',
              'version': '1.2.0',
              'description': '数学公式',
              'enabled': true,
              'rows': <Object?>[
                <String, dynamic>{'rowId': 'main', 'moduleName': 'katex'},
              ],
              'permissions': <String>['fs.read'],
            },
          ]);
        }
        expect(endpoint, PluginCenter.readBundleDetailEndpoint);
        return KernelCallResult.ok(<String, dynamic>{
          'status': 'found',
          'markdown': '# KaTeX 文档',
        });
      });

      await _pumpPanel(tester, _center(gateway));
      await tester.tap(find.text('公式渲染'));
      await tester.pumpAndSettle();

      expect(find.text('版本'), findsOneWidget);
      expect(find.text('1.2.0'), findsOneWidget);
      expect(find.text('组件'), findsOneWidget);
      expect(find.text('katex'), findsOneWidget);
      expect(find.text('权限'), findsOneWidget);
      expect(find.text('fs.read'), findsOneWidget);
      expect(find.text('# KaTeX 文档'), findsOneWidget);
    });

    testWidgets('组件没有 entryId 时不给单独开关，显示「不可单独开关」', (tester) async {
      final gateway = _FakeGateway((endpoint, args) async {
        if (endpoint == PluginCenter.listBundlesEndpoint) {
          return KernelCallResult.ok(<Object?>[
            <String, dynamic>{
              'name': 'katex',
              'title': '公式渲染',
              'version': '1.2.0',
              'enabled': true,
              // 内核：这一行没有恰好一个活跃条目承载，entryId 缺省。
              'rows': <Object?>[
                <String, dynamic>{'rowId': 'main', 'moduleName': 'katex'},
              ],
            },
          ]);
        }
        return KernelCallResult.ok(<String, dynamic>{'status': 'found', 'markdown': '# x'});
      });

      await _pumpPanel(tester, _center(gateway));
      await tester.tap(find.text('公式渲染'));
      await tester.pumpAndSettle();

      expect(find.text('不可单独开关'), findsOneWidget);
    });

    testWidgets('组件有 entryId 时开关发出 plugin-entry-set-enabled', (tester) async {
      final frames = <String>[];
      final gateway = _FakeGateway((endpoint, args) async {
        if (endpoint == PluginCenter.listBundlesEndpoint) {
          return KernelCallResult.ok(<Object?>[
            <String, dynamic>{
              'name': 'katex',
              'title': '公式渲染',
              'version': '1.2.0',
              'enabled': true,
              'rows': <Object?>[
                <String, dynamic>{
                  'rowId': 'main',
                  'moduleName': 'katex',
                  'entryId': 'loader-1',
                },
              ],
            },
          ]);
        }
        return KernelCallResult.ok(<String, dynamic>{'status': 'found', 'markdown': '# x'});
      });
      // 设了 onRequest 就走帧路径：目录必须也从帧回，否则列表是空的。
      gateway.capabilities = const <String>['plugin-management-v1'];
      gateway.onRequest = (type, payload) async {
        if (type == 'plugin-catalog') {
          return <String, dynamic>{
            'ok': true,
            'value': <Object?>[
              <String, dynamic>{
                'name': 'katex',
                'title': '公式渲染',
                'version': '1.2.0',
                'enabled': true,
                'installed': true,
                'availability': 'installation',
                'rows': <Object?>[
                  <String, dynamic>{
                    'rowId': 'main',
                    'moduleName': 'katex',
                    'entryId': 'loader-1',
                  },
                ],
              },
            ],
          };
        }
        frames.add(type);
        expect(payload['id'], 'loader-1');
        return <String, dynamic>{
          'ok': true,
          'value': <String, dynamic>{'changed': true, 'application': 'applied'},
        };
      };

      await _pumpPanel(tester, _center(gateway));
      await tester.tap(find.text('公式渲染'));
      await tester.pumpAndSettle();

      // 详情 sheet 是叠在面板上的，底层整包开关还在树里；取最后一个才是详情里的。
      await tester.tap(find.byType(Switch).last);
      await tester.pumpAndSettle();

      expect(frames, contains('plugin-entry-set-enabled'));
    });

    testWidgets('加载失败显示错误与重试，重试成功后出列表', (tester) async {
      var attempt = 0;
      final gateway = _FakeGateway((endpoint, args) async {
        attempt++;
        if (attempt == 1) {
          return KernelCallResult.failed('TIMEOUT', 'kernel call timed out');
        }
        return KernelCallResult.ok(<Object?>[
          <String, dynamic>{'name': 'katex', 'enabled': true},
        ]);
      });

      await _pumpPanel(tester, _center(gateway));

      expect(find.text('插件列表加载失败'), findsOneWidget);
      expect(find.textContaining('超时'), findsOneWidget);

      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();

      expect(find.text('katex'), findsOneWidget);
      expect(attempt, 2);
    });

    testWidgets('能力缺失显示明确占位，不抛异常', (tester) async {
      final gateway = _FakeGateway((endpoint, args) async {
        fail('能力缺失时不应发内核帧');
      });

      await _pumpPanel(tester, _center(gateway, available: false));

      expect(find.text('当前连接不支持插件管理'), findsOneWidget);
      expect(gateway.calls, isEmpty);
    });
  });
  // ── 安装主链（issue #10）：只走帧，不回落内核端点 ──────────────────────
  group('PluginCenter 安装主链', () {
    /// 造一个「能力位齐全」的 gateway，并记录所有帧请求。
    ({_FakeGateway gateway, List<_FrameCall> frames}) framesGateway(
      Future<Map<String, dynamic>> Function(String type, Map<String, dynamic> payload)
      handler,
    ) {
      final frames = <_FrameCall>[];
      final gateway = _FakeGateway((endpoint, args) async {
        fail('安装主链只走帧，不应发内核端点 $endpoint');
      });
      gateway.capabilities = const <String>[
        'plugin-management-v1',
        'plugin-updates-v1',
      ];
      gateway.onRequest = (type, payload) {
        frames.add(_FrameCall(type, payload));
        return handler(type, payload);
      };
      return (gateway: gateway, frames: frames);
    }

    test('inspect 走 plugin-inspect，解析 accepted 与 refused', () async {
      final env = framesGateway((type, payload) async {
        expect(type, 'plugin-inspect');
        expect(payload['spec'], 'dsh-plugin-whale-pet');
        return <String, dynamic>{
          'kind': 'accepted',
          'value': <String, dynamic>{
            'status': 'accepted',
            'kind': 'registry',
            'name': 'dsh-plugin-whale-pet',
            'version': '1.2.3',
            'bundle': true,
            'registry': 'https://registry.npmjs.org',
          },
        };
      });
      final inspection = await _center(env.gateway).inspect(
        '  dsh-plugin-whale-pet  ',
      );

      expect(inspection.accepted, isTrue);
      expect(inspection.name, 'dsh-plugin-whale-pet');
      expect(inspection.version, '1.2.3');
      expect(inspection.bundle, isTrue);
      expect(env.frames, hasLength(1));
    });

    test('inspect 被拒时给出中文原因', () async {
      final env = framesGateway((type, payload) async {
        return <String, dynamic>{
          'kind': 'accepted',
          'value': <String, dynamic>{
            'status': 'refused',
            'problem': 'already-installed',
            'reason': 'bundle already present',
          },
        };
      });
      final inspection = await _center(env.gateway).inspect('x');
      expect(inspection.refused, isTrue);
      expect(inspection.problemLabel, '已经装过了');
    });

    test('空 spec 直接报错，不发请求', () async {
      final env = framesGateway((type, payload) async => fail('不应发请求'));
      await expectLater(
        _center(env.gateway).inspect('   '),
        throwsA(
          isA<RequestException>().having(
            (e) => e.message,
            'message',
            contains('请填写插件包名或地址'),
          ),
        ),
      );
      expect(env.frames, isEmpty);
    });

    test('install 带 installId，回执里能读回同一个 id', () async {
      final env = framesGateway((type, payload) async {
        expect(type, 'plugin-install');
        expect(payload['spec'], 'dsh-plugin-whale-pet');
        expect(payload['installId'], 'req-1');
        return <String, dynamic>{
          'kind': 'plugin-install-result',
          'value': <String, dynamic>{
            'changed': true,
            'application': 'applied',
            'enabled': true,
          },
        };
      });
      final result = await _center(env.gateway).install(
        'dsh-plugin-whale-pet',
        installId: 'req-1',
      );
      expect(result.installId, 'req-1');
      expect(result.result.changed, isTrue);
    });

    test('installStatus 无记录时返回 null，不抛异常', () async {
      final env = framesGateway((type, payload) async {
        expect(type, 'plugin-install-status');
        expect(payload['installId'], 'req-1');
        // 内核没有这次安装的记录时，桥回 `value: null`。
        return <String, dynamic>{'ok': true, 'value': null};
      });
      expect(await _center(env.gateway).installStatus('req-1'), isNull);
    });

    test('cancelInstall 走 plugin-install-cancel', () async {
      final env = framesGateway((type, payload) async {
        expect(type, 'plugin-install-cancel');
        expect(payload['installId'], 'req-1');
        return <String, dynamic>{
          'kind': 'plugin-install-cancel',
          'value': <String, dynamic>{'status': 'cancelled'},
        };
      });
      final out = await _center(env.gateway).cancelInstall('req-1');
      expect(out.status, 'cancelled');
    });

    test('remove 成功返回结果，失败抛中文', () async {
      final env = framesGateway((type, payload) async {
        expect(type, 'plugin-remove');
        expect(payload['name'], 'katex');
        return <String, dynamic>{
          'kind': 'plugin-remove',
          'value': <String, dynamic>{
            'changed': true,
            'application': 'failed',
            'error': <String, dynamic>{'code': 'IN_USE', 'message': 'still in use'},
          },
        };
      });
      await expectLater(
        _center(env.gateway).remove('katex'),
        throwsA(
          isA<RequestException>().having(
            (e) => e.message,
            'message',
            contains('卸载失败'),
          ),
        ),
      );
    });

    test('remove 的 restart-required 算成功', () async {
      final env = framesGateway((type, payload) async {
        return <String, dynamic>{
          'kind': 'plugin-remove',
          'value': <String, dynamic>{
            'changed': true,
            'application': 'restart-required',
            'restartReason': 'profile 只在启动时应用更改',
          },
        };
      });
      final out = await _center(env.gateway).remove('katex');
      expect(out.application, PluginApplication.restartRequired);
    });

    test('update 传 name + version', () async {
      final env = framesGateway((type, payload) async {
        expect(type, 'plugin-update');
        expect(payload['name'], 'katex');
        expect(payload['version'], '2.0.0');
        return <String, dynamic>{
          'kind': 'plugin-update-result',
          'value': <String, dynamic>{
            'from': '1.0.0',
            'to': '2.0.0',
            'step': 'done',
            'result': <String, dynamic>{'changed': true, 'application': 'applied'},
          },
        };
      });
      final out = await _center(env.gateway).update(name: 'katex', version: '2.0.0');
      expect(out.from, '1.0.0');
      expect(out.to, '2.0.0');
    });

    test('versions 解析 listed 与未列出的原因', () async {
      final env = framesGateway((type, payload) async {
        expect(type, 'plugin-versions');
        expect(payload['name'], 'katex');
        return <String, dynamic>{
          'kind': 'plugin-versions',
          'value': <String, dynamic>{
            'status': 'listed',
            'versions': <Object?>[
              <String, dynamic>{'version': '2.0.0', 'published': '2026-12-01'},
            ],
          },
        };
      });
      final list = await _center(env.gateway).versions('katex');
      expect(list.listed, isTrue);
      expect(list.versions, hasLength(1));
    });

    test('registries 解析安装源', () async {
      final env = framesGateway((type, payload) async {
        expect(type, 'plugin-registries');
        return <String, dynamic>{
          'kind': 'plugin-registries',
          'value': <String, dynamic>{
            'registries': <Object?>[
              <String, dynamic>{'url': 'https://registry.npmjs.org', 'kind': 'official'},
            ],
          },
        };
      });
      final out = await _center(env.gateway).registries();
      expect(out.raw, isNotEmpty);
    });

    test('setEntryEnabled 走 plugin-entry-set-enabled', () async {
      final env = framesGateway((type, payload) async {
        expect(type, 'plugin-entry-set-enabled');
        expect(payload['id'], 'entry-1');
        expect(payload['enabled'], false);
        return <String, dynamic>{
          'kind': 'plugin-entry-set-enabled',
          'value': <String, dynamic>{'changed': true, 'application': 'applied', 'enabled': false},
        };
      });
      final out = await _center(env.gateway).setEntryEnabled('entry-1', false);
      expect(out.enabled, isFalse);
    });

    test('能力位缺席时整族报「不支持」，不发任何帧', () async {
      final gateway = _FakeGateway((endpoint, args) async => fail('不应发内核端点'));
      gateway.capabilities = const <String>[];
      await expectLater(
        _center(gateway).remove('katex'),
        throwsA(
          isA<RequestException>().having(
            (e) => e.code,
            'code',
            'NOT_SUPPORTED',
          ),
        ),
      );
    });
  });

  // ── UI：卸载确认与安装入口（issue #10） ────────────────────────────────
  group('PluginsPanel 安装/卸载入口', () {
    PluginCenter framesCenter(
      _FakeGateway gateway,
      Future<Map<String, dynamic>> Function(
        String type,
        Map<String, dynamic> payload,
      ) handler,
    ) {
      gateway.capabilities = const <String>[
        'plugin-management-v1',
        'plugin-updates-v1',
      ];
      gateway.onRequest = handler;
      return PluginCenter(
        gateway,
        kernelCall: gateway.kernelCall,
        kernelAvailableOverride: true,
      );
    }

    testWidgets('列表头显示数量与「添加插件」入口', (tester) async {
      final gateway = _FakeGateway((endpoint, args) async {
        return KernelCallResult.ok(<Object?>[
          <String, dynamic>{'name': 'katex', 'version': '1.0.0', 'enabled': true},
        ]);
      });
      await _pumpPanel(tester, _center(gateway));

      expect(find.text('已安装 1 个'), findsOneWidget);
      expect(find.text('添加插件'), findsOneWidget);
      expect(find.byTooltip('卸载'), findsOneWidget);
    });

    testWidgets('卸载要先确认；取消则不发请求', (tester) async {
      var removed = 0;
      final gateway = _FakeGateway((endpoint, args) async {
        return KernelCallResult.ok(<Object?>[
          <String, dynamic>{'name': 'katex', 'version': '1.0.0', 'enabled': true},
        ]);
      });
      final center = framesCenter(gateway, (type, payload) async {
        if (type == 'plugin-catalog') {
          return <String, dynamic>{
            'ok': true,
            'value': <Object?>[
              <String, dynamic>{'name': 'katex', 'version': '1.0.0', 'enabled': true},
            ],
          };
        }
        removed++;
        return <String, dynamic>{
          'ok': true,
          'value': <String, dynamic>{'changed': true, 'application': 'applied'},
        };
      });
      await _pumpPanel(tester, center);

      await tester.tap(find.byTooltip('卸载'));
      await tester.pumpAndSettle();
      expect(find.text('卸载「katex」？'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(removed, 0);
      expect(find.text('katex'), findsOneWidget);
    });

    testWidgets('确认卸载后行消失并发出 plugin-remove', (tester) async {
      final sent = <String>[];
      final gateway = _FakeGateway((endpoint, args) async {
        return KernelCallResult.ok(<Object?>[
          <String, dynamic>{'name': 'katex', 'version': '1.0.0', 'enabled': true},
        ]);
      });
      final center = framesCenter(gateway, (type, payload) async {
        if (type == 'plugin-catalog') {
          return <String, dynamic>{
            'ok': true,
            'value': <Object?>[
              <String, dynamic>{'name': 'katex', 'version': '1.0.0', 'enabled': true},
            ],
          };
        }
        sent.add(type);
        return <String, dynamic>{
          'ok': true,
          'value': <String, dynamic>{'changed': true, 'application': 'applied'},
        };
      });
      await _pumpPanel(tester, center);

      await tester.tap(find.byTooltip('卸载'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('卸载').last);
      await tester.pumpAndSettle();

      expect(sent, contains('plugin-remove'));
      expect(find.text('katex'), findsNothing);
    });

    testWidgets('添加插件：预检被拒时显示中文原因且不能装', (tester) async {
      final gateway = _FakeGateway((endpoint, args) async {
        return KernelCallResult.ok(<Object?>[
          <String, dynamic>{'name': 'katex', 'version': '1.0.0', 'enabled': true},
        ]);
      });
      final center = framesCenter(gateway, (type, payload) async {
        if (type == 'plugin-catalog') {
          return <String, dynamic>{
            'ok': true,
            'value': <Object?>[
              <String, dynamic>{'name': 'katex', 'version': '1.0.0', 'enabled': true},
            ],
          };
        }
        expect(type, 'plugin-inspect');
        return <String, dynamic>{
          'ok': true,
          'value': <String, dynamic>{
            'status': 'refused',
            'problem': 'not-found',
            'reason': 'no such package',
          },
        };
      });
      await _pumpPanel(tester, center);

      await tester.tap(find.text('添加插件'));
      await tester.pumpAndSettle();
      expect(find.text('添加插件'), findsWidgets);

      await tester.enterText(find.byType(TextField), 'no-such-plugin');
      await tester.tap(find.text('检查'));
      await tester.pumpAndSettle();

      // 被拒后按钮回到「检查」，不该出现可点的「安装」。
      expect(find.text('安装'), findsNothing);
    });
  });
}
