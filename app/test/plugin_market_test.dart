// 插件市场桥接层的单测（issue #9）。
//
// 钉三件事：本地化字段怎么取值、installation 状态怎么映射、能力判定与错误码怎么翻。
// 不连真桥 —— kernelCall 用注入的假实现。

import 'package:dshchat/bridge/gateway.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MarketIndexSource', () {
    test('本地化标题优先中文', () {
      final s = MarketIndexSource.fromJson({
        'url': 'https://example.com/index.json',
        'title': {'en': 'Official', 'zh-CN': '官方市场'},
      });
      expect(s, isNotNull);
      expect(s!.title, '官方市场');
      expect(s.label, '官方市场');
    });

    test('标题是字符串时直接用', () {
      final s = MarketIndexSource.fromJson({
        'url': 'https://example.com/i.json',
        'title': 'Plain',
      });
      expect(s!.title, 'Plain');
    });

    test('没有标题时退到主机名', () {
      final s = MarketIndexSource.fromJson({'url': 'https://market.test/x.json'});
      expect(s!.title, isNull);
      expect(s.label, 'market.test');
    });

    test('带 error 的源标记为不可用', () {
      final s = MarketIndexSource.fromJson({
        'url': 'https://a.b/c.json',
        'error': 'fetch failed',
      });
      expect(s!.usable, isFalse);
      expect(s.error, 'fetch failed');
    });

    test('缺 url 的条目直接丢掉', () {
      expect(MarketIndexSource.fromJson({'title': 'x'}), isNull);
      expect(MarketIndexSource.fromJson('not a map'), isNull);
    });
  });

  group('MarketInstallState', () {
    test('五个内核取值都认得', () {
      expect(
        MarketInstallState.fromWire('installed'),
        MarketInstallState.installed,
      );
      expect(
        MarketInstallState.fromWire('update-available'),
        MarketInstallState.updateAvailable,
      );
      expect(
        MarketInstallState.fromWire('not-installed'),
        MarketInstallState.notInstalled,
      );
      expect(
        MarketInstallState.fromWire('provided'),
        MarketInstallState.provided,
      );
      expect(
        MarketInstallState.fromWire('different-version'),
        MarketInstallState.differentVersion,
      );
    });

    test('不认识的取值降级成 unknown，不抛', () {
      expect(MarketInstallState.fromWire('brand-new-state'), MarketInstallState.unknown);
      expect(MarketInstallState.fromWire(null), MarketInstallState.unknown);
      expect(MarketInstallState.fromWire(42), MarketInstallState.unknown);
    });
  });

  group('MarketEntry / MarketPage', () {
    test('解析一条完整条目', () {
      final e = MarketEntry.fromJson({
        'name': '@x/plugin',
        'title': {'zh-CN': '某插件', 'en': 'Some plugin'},
        'description': {'zh-CN': '干活的'},
        'author': 'someone',
        'defaultVersion': '1.2.0',
        'installation': {'status': 'update-available', 'installedVersion': '1.1.0'},
      });
      expect(e, isNotNull);
      expect(e!.name, '@x/plugin');
      expect(e.title, '某插件');
      expect(e.description, '干活的');
      expect(e.author, 'someone');
      expect(e.defaultVersion, '1.2.0');
      expect(e.installState, MarketInstallState.updateAvailable);
      expect(e.installedVersion, '1.1.0');
    });

    test('没标题时用包名当标题', () {
      final e = MarketEntry.fromJson({'name': 'bare'});
      expect(e!.title, 'bare');
    });

    test('缺 installation 时状态是 unknown，不崩', () {
      final e = MarketEntry.fromJson({'name': 'bare'});
      expect(e!.installState, MarketInstallState.unknown);
    });

    test('缺 name 的条目丢掉', () {
      expect(MarketEntry.fromJson({'title': 'x'}), isNull);
    });

    test('分页：nextOffset 与 hasMore', () {
      final page = MarketPage.fromJson({
        'title': {'zh-CN': '官方'},
        'entries': [
          {'name': 'a'},
          {'name': 'b'},
          'garbage',
        ],
        'total': 42,
        'nextOffset': 20,
      });
      expect(page.entries.length, 2);
      expect(page.total, 42);
      expect(page.nextOffset, 20);
      expect(page.hasMore, isTrue);
      expect(page.indexTitle, '官方');
    });

    test('末页 nextOffset 为 null', () {
      final page = MarketPage.fromJson({
        'entries': <Object>[],
        'total': 0,
        'nextOffset': null,
      });
      expect(page.hasMore, isFalse);
    });
  });

  group('PluginMarketCenter', () {
    PluginMarketCenter centerWith(
      Future<KernelCallResult> Function(String, Map<String, dynamic>?) call, {
      bool? available,
    }) {
      return PluginMarketCenter(
        GatewayClient(baseUrl: 'http://127.0.0.1:1'),
        kernelCall: call,
        availableOverride: available,
      );
    }

    test('search 组出的 query 满足内核必填项', () async {
      Map<String, dynamic>? seenArgs;
      final c = centerWith((endpoint, args) async {
        expect(endpoint, PluginMarketCenter.searchEndpoint);
        seenArgs = args;
        return const KernelCallResult.ok({
          'entries': <Object>[],
          'total': 0,
          'nextOffset': null,
        });
      });
      await c.search('https://i/x.json', text: '  ');
      final query = seenArgs!['query'] as Map<String, dynamic>;
      // 无搜索词按索引原序；有搜索词才按相关度。
      expect(query['sort'], {'kind': 'index'});
      expect(query.containsKey('text'), isFalse);
      expect(query['offset'], 0);
      expect(query['limit'], PluginMarketCenter.defaultLimit);
      expect(seenArgs!['url'], 'https://i/x.json');
    });

    test('有搜索词时按相关度排序并带上 text', () async {
      Map<String, dynamic>? seenArgs;
      final c = centerWith((endpoint, args) async {
        seenArgs = args;
        return const KernelCallResult.ok({
          'entries': <Object>[],
          'total': 0,
          'nextOffset': null,
        });
      });
      await c.search('https://i/x.json', text: '  翻译  ');
      final query = seenArgs!['query'] as Map<String, dynamic>;
      expect(query['sort'], {'kind': 'relevance'});
      expect(query['text'], '翻译');
    });

    test('limit 超出内核上限时夹到 100', () async {
      Map<String, dynamic>? seenArgs;
      final c = centerWith((endpoint, args) async {
        seenArgs = args;
        return const KernelCallResult.ok({
          'entries': <Object>[],
          'total': 0,
          'nextOffset': null,
        });
      });
      await c.search('https://i/x.json', limit: 500);
      expect((seenArgs!['query'] as Map)['limit'], PluginMarketCenter.maxLimit);
    });

    test('listIndexes 解析数组', () async {
      final c = centerWith(
        (endpoint, args) async => const KernelCallResult.ok([
          {'url': 'https://a/1.json', 'title': 'A'},
          {'url': 'https://b/2.json', 'error': 'boom'},
        ]),
      );
      final list = await c.listIndexes();
      expect(list.length, 2);
      expect(list[0].label, 'A');
      expect(list[1].usable, isFalse);
    });

    test('readDetail 取正文；没有文档时返回 null', () async {
      final withBody = centerWith(
        (endpoint, args) async => const KernelCallResult.ok({'body': '# 标题\n正文'}),
      );
      expect(await withBody.readDetail('u', 'n', '1.0.0'), '# 标题\n正文');

      final empty = centerWith(
        (endpoint, args) async => const KernelCallResult.ok({'status': 'none'}),
      );
      expect(await empty.readDetail('u', 'n', '1.0.0'), isNull);
    });

    test('内核错误码翻成中文', () async {
      final c = centerWith(
        (endpoint, args) async => const KernelCallResult.failed(
          'plugin-market/fetch-failed',
          'getaddrinfo ENOTFOUND',
        ),
      );
      await expectLater(
        c.listIndexes(),
        throwsA(
          isA<RequestException>()
              .having((e) => e.code, 'code', 'plugin-market/fetch-failed')
              .having((e) => e.message, 'message', contains('索引源拉取失败')),
        ),
      );
    });

    test('白名单没放行时给出明确原因', () async {
      final c = centerWith(
        (endpoint, args) async => const KernelCallResult.failed(
          'METHOD_NOT_ALLOWED',
          'not allowlisted',
        ),
      );
      await expectLater(
        c.listIndexes(),
        throwsA(
          isA<RequestException>().having(
            (e) => e.message,
            'message',
            contains('插件市场失败'),
          ),
        ),
      );
    });

    test('available 由注入覆盖决定', () {
      final c = centerWith(
        (endpoint, args) async => const KernelCallResult.failed('X', 'x'),
        available: true,
      );
      expect(c.available, isTrue);
    });
  });
}
