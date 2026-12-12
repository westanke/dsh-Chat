// 客户端环境简报：字段顺序/取值/裁剪，以及关掉开关后一个字节都不带。
import 'dart:convert';

import 'package:dshchat/bridge/client_brief.dart';
import 'package:dshchat/design/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 需要 binding 才能问平台通道要版本号（本文件内初始化只影响本 isolate）。
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    ClientBrief.debugReset();
    appSettings.setClientBrief(true);
  });

  group('describe', () {
    test('字段顺序固定、缺省字段省略', () {
      final map = ClientBrief.describe(
        version: '1.0.61+62',
        platform: 'iOS',
        osVersion: '18.2 (22C152)',
        locale: 'en',
        theme: 'dark',
        fontScale: 1.15,
        width: 390.6,
        height: 844.2,
        dpr: 3,
      );
      expect(map.keys.toList(), [
        'name',
        'platform',
        'version',
        'osVersion',
        'locale',
        'theme',
        'fontScale',
        'screen',
      ]);
      expect(map['name'], 'dsh-chat');
      expect(map['platform'], 'ios', reason: '平台名统一小写');
      expect(map['fontScale'], 1.15);
      expect(map['screen'], {'w': 391, 'h': 844, 'dpr': 3.0});
    });

    test('没有版本/屏幕时不写这两个键，值做长度裁剪', () {
      final map = ClientBrief.describe(
        version: null,
        platform: 'android',
        osVersion: '   ',
        locale: 'zh-CN',
        theme: 'system',
        fontScale: 1,
        width: 0,
        height: 0,
        dpr: 1,
      );
      expect(map.containsKey('version'), isFalse);
      expect(map.containsKey('osVersion'), isFalse, reason: '空白系统串不申报');
      expect(map.containsKey('screen'), isFalse);
      expect(map['theme'], 'system');
    });

    test('超长系统串与平台串被截断（不撑爆请求头）', () {
      final map = ClientBrief.describe(
        version: 'x' * 100,
        platform: 'y' * 100,
        osVersion: 'z' * 200,
        locale: 'en',
        theme: 'dark',
        fontScale: 1,
        width: 360,
        height: 780,
        dpr: 2,
      );
      expect((map['version']! as String).length, 32);
      expect((map['platform']! as String).length, 16);
      expect((map['osVersion']! as String).length, 48);
      expect(jsonEncode(map).length, lessThan(400));
    });
  });

  group('开关', () {
    test('关掉后 payload 与 headers 都为空（与未实现前逐字相同）', () async {
      appSettings.setClientBrief(false);
      ClientBrief.debugReset();
      expect(await ClientBrief.payload(), isNull);
      expect(await ClientBrief.headers(), isEmpty);
    });

    test('打开后 headers 带固定头名（无平台通道时省略 version）', () async {
      appSettings.setClientBrief(true);
      ClientBrief.debugReset();
      final headers = await ClientBrief.headers();
      expect(headers.keys, [ClientBrief.header]);
      final decoded = jsonDecode(headers[ClientBrief.header]!) as Map;
      expect(decoded['name'], 'dsh-chat');
      expect(decoded['locale'], isNotEmpty);
      expect(decoded.containsKey('platform'), isTrue);
    });
  });
}
