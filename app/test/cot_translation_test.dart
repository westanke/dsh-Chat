/// 思考与回复翻译（`cotTranslation/*`）的纯逻辑回归。
///
/// 只测**不依赖真实连接**的部分：快照解析、缓存键、错误码翻人话、能力判定。
/// 「真的能调到内核」属于联调范畴（需要装了翻译 bundle 的桥）。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CotTranslationSnapshot', () {
    test('完整快照逐字段解析', () {
      final snap = CotTranslationSnapshot.fromJson({
        'maxTextChars': 4000,
        'preferences': {'provider': 'bing', 'targetLanguage': 'zh-Hans'},
        'availableProviders': ['google', 'bing'],
      });
      expect(snap.maxTextChars, 4000);
      expect(snap.provider, 'bing');
      expect(snap.targetLanguage, 'zh-Hans');
      expect(snap.availableProviders, ['google', 'bing']);
      expect(snap.cacheKeyPrefix, 'bing|zh-Hans');
    });

    test('缺字段时落到安全默认值，不抛', () {
      // 形状不认识时宁可给「不能翻」的保守值，也别让界面炸。
      final snap = CotTranslationSnapshot.fromJson(const {});
      expect(snap.maxTextChars, kCotTranslationDefaultMaxTextChars);
      expect(snap.provider, '');
      // 缺 targetLanguage 时按 auto（跟随界面语言），这是内核的默认值。
      expect(snap.targetLanguage, 'auto');
      expect(snap.availableProviders, isEmpty);
    });

    test('preferences 不是对象时也不炸', () {
      final snap = CotTranslationSnapshot.fromJson({
        'maxTextChars': 100,
        'preferences': 'oops',
      });
      expect(snap.provider, '');
      expect(snap.targetLanguage, 'auto');
    });
  });

  group('CotTranslationCache', () {
    test('同 provider + 同语言 + 同文本命中，任一不同都未命中', () {
      final cache = CotTranslationCache();
      cache.store('bing|auto', 'hello', '你好');
      expect(cache.lookup('bing|auto', 'hello'), '你好');
      // 换 provider：同文本也不复用（不同翻译源结果不同）。
      expect(cache.lookup('google|auto', 'hello'), isNull);
      // 换语言：同理。
      expect(cache.lookup('bing|zh-Hans', 'hello'), isNull);
      // 换文本。
      expect(cache.lookup('bing|auto', 'world'), isNull);
      expect(cache.length, 1);
    });

    test('clear 之后全空', () {
      final cache = CotTranslationCache();
      cache.store('bing|auto', 'a', 'A');
      cache.clear();
      expect(cache.lookup('bing|auto', 'a'), isNull);
      expect(cache.length, 0);
    });
  });

  group('CotTranslationResult', () {
    test('成功带译文、无原因；失败带原因、无译文', () {
      const ok = CotTranslationResult.ok('译文');
      expect(ok.ok, isTrue);
      expect(ok.text, '译文');
      expect(ok.reason, isNull);

      const bad = CotTranslationResult.failed('原因');
      expect(bad.ok, isFalse);
      expect(bad.text, isNull);
      expect(bad.reason, '原因');
    });
  });

  group('CotTranslator 能力判定（不连网）', () {
    // 不真的连桥：`GatewayClient` 构造不建连，能力位与目录用测试钩子塞。
    GatewayClient freshGateway() => GatewayClient(baseUrl: 'http://127.0.0.1:1');

    test('能力位缺失时 supported=false，translate 直接失败不抛', () async {
      final gw = freshGateway();
      final t = gw.translator;
      expect(t.supported, isFalse);
      final r = await t.translate('hello', sessionId: 's1');
      expect(r.ok, isFalse);
      expect(r.reason, isNotNull);
    });

    test('没有 sessionId 时直接失败（桥的 sessions 维度要求它）', () async {
      // 桥给 translate 声明了 sessions 第二维，取不到 id 一律回 session-not-found；
      // 客户端不该白跑一次往返。这条钉住「早失败」。
      final gw = freshGateway();
      gw.capabilities = const ['translation-v1', 'kernel-call-v1'];
      gw.debugSetKernelCatalog(const [
        KernelEndpoint(
          endpoint: kCotTranslationLimitsEndpoint,
          scope: 'chat.read',
          summary: '翻译设置',
        ),
        KernelEndpoint(
          endpoint: kCotTranslationTranslateEndpoint,
          scope: 'chat.read',
          summary: '翻译文本',
          wires: ['request'],
        ),
      ]);
      final r = await gw.translator.translate('一段足够长的文本');
      expect(r.ok, isFalse);
      expect(r.reason, '当前没有可翻译的会话');
    });

    test('只有能力位、目录为空时仍 supported=false', () {
      final gw = freshGateway();
      gw.capabilities = const ['translation-v1', 'kernel-call-v1'];
      // 目录没到（老桥或内核没装）——不能只凭位就出入口。
      expect(gw.translator.supported, isFalse);
    });

    test('能力位 + 两个端点都在目录里才 supported=true', () {
      final gw = freshGateway();
      gw.capabilities = const ['translation-v1', 'kernel-call-v1'];
      gw.debugSetKernelCatalog(const [
        KernelEndpoint(
          endpoint: kCotTranslationLimitsEndpoint,
          scope: 'chat.read',
          summary: '翻译设置',
        ),
        KernelEndpoint(
          endpoint: kCotTranslationTranslateEndpoint,
          scope: 'chat.read',
          summary: '翻译文本',
          wires: ['request'],
        ),
      ]);
      expect(gw.translator.supported, isTrue);
    });

    test('只装了一半（缺 translate）时不 supported', () {
      final gw = freshGateway();
      gw.capabilities = const ['translation-v1', 'kernel-call-v1'];
      gw.debugSetKernelCatalog(const [
        KernelEndpoint(
          endpoint: kCotTranslationLimitsEndpoint,
          scope: 'chat.read',
          summary: '翻译设置',
        ),
      ]);
      expect(gw.translator.supported, isFalse);
    });

    test('kernel-call-v1 缺席时即便有 translation-v1 也不 supported', () {
      final gw = freshGateway();
      gw.capabilities = const ['translation-v1'];
      gw.debugSetKernelCatalog(const [
        KernelEndpoint(
          endpoint: kCotTranslationLimitsEndpoint,
          scope: 'chat.read',
          summary: '翻译设置',
        ),
        KernelEndpoint(
          endpoint: kCotTranslationTranslateEndpoint,
          scope: 'chat.read',
          summary: '翻译文本',
          wires: ['request'],
        ),
      ]);
      expect(gw.translator.supported, isFalse);
    });
  });
}
