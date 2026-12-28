/// iroh 隧道客户端侧（`lib/bridge/iroh.dart`）的单元测试。
///
/// 钉住四类会静默变坏的东西：
/// 1. **参数形状**：sidecar 的 CLI 是外部契约，拼错一个开关就是「进程起得来但隧道不通」；
/// 2. **自建中继必填**：`custom` 没有 https 地址必须当场报错，不许静默退回公共中继；
/// 3. **回落语义**：没有 ticket / 进程秒退 / 探测超时都必须抛异常让调用方走旧路径，
///    绝不能返回一个「看起来就绪」的隧道；
/// 4. **配置码解析**：DSH1 里的 `iroh.ticket` 要真的进到主机记录里，否则开关永远没作用。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dshchat/bridge/hosts.dart';
import 'package:dshchat/bridge/iroh.dart';
import 'package:dshchat/design/app_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('irohDialArgs', () {
    test('builds dial arguments for the default (ap) relay', () {
      expect(
        irohDialArgs(ticket: 'abc@1.2.3.4:4433', port: 18443),
        [
          'dial',
          '--ticket',
          'abc@1.2.3.4:4433',
          '--listen',
          '127.0.0.1:18443',
          '--relay-mode',
          'ap',
        ],
      );
    });

    test('only passes the relay url in custom mode', () {
      final custom = irohDialArgs(
        ticket: 't',
        port: 1,
        relayMode: IrohRelayMode.custom,
        relayUrl: ' https://relay.example.com ',
      );
      expect(custom.sublist(custom.length - 2), [
        '--relay-url',
        'https://relay.example.com',
      ]);
      final off = irohDialArgs(
        ticket: 't',
        port: 1,
        relayMode: IrohRelayMode.off,
        relayUrl: 'https://ignored.example.com',
      );
      expect(off.contains('--relay-url'), isFalse);
    });
  });

  group('validIrohRelayUrl', () {
    test('accepts only https with a host', () {
      expect(validIrohRelayUrl('https://relay.example.com'), isTrue);
      expect(validIrohRelayUrl('https://relay.example.com:8443'), isTrue);
      expect(validIrohRelayUrl('http://relay.example.com'), isFalse);
      expect(validIrohRelayUrl('relay.example.com'), isFalse);
      expect(validIrohRelayUrl('  '), isFalse);
    });
  });

  group('IrohRelayMode', () {
    test('parses wire names and defaults to ap', () {
      expect(IrohRelayMode.fromName('custom'), IrohRelayMode.custom);
      expect(IrohRelayMode.fromName('off'), IrohRelayMode.off);
      expect(IrohRelayMode.fromName('bogus'), IrohRelayMode.ap);
      expect(IrohRelayMode.fromName(null), IrohRelayMode.ap);
    });
  });

  group('irohPlatformSupported', () {
    test('桌面走 sidecar、Android 走 JNI、鸿蒙与 iOS 走 FFI', () {
      expect(irohPlatformSupported(TargetPlatform.android), isTrue);
      expect(irohPlatformSupported(TargetPlatform.linux), isTrue);
      expect(irohPlatformSupported(TargetPlatform.macOS), isTrue);
      expect(irohPlatformSupported(TargetPlatform.windows), isTrue);
      // 鸿蒙 2026-12-10 起进程内 FFI（`lib/bridge/iroh_ffi.dart`），沙箱不允许 exec
      // 所以它不是「sidecar 平台」，但也不算不支持。
      expect(irohPlatformSupported(TargetPlatform.ohos), isTrue);
      // iOS 2026-12-28 起静态链接 libiroh_serve.a，同一套 C ABI 进程内 FFI。
      expect(irohPlatformSupported(TargetPlatform.iOS), isTrue);
    });
  });

  group('IrohLauncher', () {
    test('returns a running tunnel once the probe succeeds', () async {
      final launcher = IrohLauncher(
        spawn: (bin, args) => Process.start('sleep', ['5']),
        probe: (url, timeout) async => true,
      );
      final tunnel = await launcher.start(
        ticket: 'abc@1.2.3.4:4433',
        binPath: '/nonexistent',
      );
      expect(tunnel.running, isTrue);
      expect(tunnel.baseUrl, startsWith('http://127.0.0.1:'));
      expect(int.parse(tunnel.baseUrl.split(':').last), greaterThan(0));
      await tunnel.stop();
      expect(tunnel.running, isFalse);
    });

    test('refuses an empty ticket instead of starting a useless process', () async {
      var spawned = false;
      final launcher = IrohLauncher(
        spawn: (bin, args) {
          spawned = true;
          return Process.start('sleep', ['5']);
        },
        probe: (url, timeout) async => true,
      );
      await expectLater(
        launcher.start(ticket: '   ', binPath: '/bin/true'),
        throwsA(isA<IrohLaunchException>()),
      );
      expect(spawned, isFalse);
    });

    test('refuses a custom relay without a valid https url', () async {
      final launcher = IrohLauncher(
        spawn: (bin, args) => Process.start('sleep', ['5']),
        probe: (url, timeout) async => true,
      );
      await expectLater(
        launcher.start(
          ticket: 'abc@1.2.3.4:4433',
          binPath: '/bin/true',
          relayMode: IrohRelayMode.custom,
          relayUrl: 'http://relay.local',
        ),
        throwsA(isA<IrohLaunchException>()),
      );
    });

    test('reports a sidecar that exits immediately', () async {
      final launcher = IrohLauncher(
        spawn: (bin, args) => Process.start('false', const []),
        probe: (url, timeout) async => false,
      );
      await expectLater(
        launcher.start(ticket: 'abc@1.2.3.4:4433', binPath: '/bin/true'),
        throwsA(isA<IrohLaunchException>()),
      );
    });

    test('times out when the tunnel never becomes reachable', () async {
      final launcher = IrohLauncher(
        spawn: (bin, args) => Process.start('sleep', ['30']),
        probe: (url, timeout) async => false,
        probeTimeout: const Duration(milliseconds: 600),
      );
      await expectLater(
        launcher.start(ticket: 'abc@1.2.3.4:4433', binPath: '/bin/true'),
        throwsA(isA<IrohLaunchException>()),
      );
    });

    test('reports a spawn failure (missing binary) as a launch exception', () async {
      final launcher = IrohLauncher(
        spawn: (bin, args) async => throw const ProcessException('x', []),
        probe: (url, timeout) async => true,
      );
      await expectLater(
        launcher.start(ticket: 'abc@1.2.3.4:4433', binPath: '/missing'),
        throwsA(isA<IrohLaunchException>()),
      );
    });
  });

  group('DshHost iroh ticket', () {
    test('survives a JSON round-trip and folds blanks to null', () {
      final host = DshHost(
        id: 'x',
        displayName: 'n',
        baseUrl: 'http://h:3090',
        lastUsedAt: 1,
        irohTicket: 'abc@1.2.3.4:4433',
      );
      final back = DshHost.fromJson(host.toJson());
      expect(back.irohTicket, 'abc@1.2.3.4:4433');
      expect(
        DshHost.fromJson({...host.toJson(), 'irohTicket': '  '}).irohTicket,
        isNull,
      );
    });

    test('decodeDsh1 picks up the bridge-provided iroh ticket', () {
      const json =
          '{"displayName":"桥","endpoints":[{"baseUrl":"http://h:3090"}],'
          '"token":"tk","iroh":{"ticket":"endpointabc@1.2.3.4:4433","relayMode":"ap"}}';
      final host = decodeDsh1('DSH1:${_b64Url(json)}');
      expect(host, isNotNull);
      expect(host!.irohTicket, 'endpointabc@1.2.3.4:4433');
      expect(host.baseUrl, 'http://h:3090');
    });

    test('decodeDsh1 tolerates a code without the iroh field', () {
      final host = decodeDsh1(
        'DSH1:${_b64Url('{"displayName":"桥","endpoints":[{"baseUrl":"http://h:3090"}]}')}',
      );
      expect(host, isNotNull);
      expect(host!.irohTicket, isNull);
    });
  });

  group('AppSettings iroh preferences', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('defaults to disabled with the public relay', () async {
      final settings = AppSettings();
      await settings.load();
      expect(settings.irohEnabled, isFalse);
      expect(settings.irohRelayMode, 'ap');
      expect(settings.irohRelayUrl, '');
    });

    test('round-trips the switch, relay mode and url', () async {
      final first = AppSettings();
      await first.load();
      first.setIrohEnabled(true);
      first.setIrohRelay('custom', 'https://relay.example.com');
      await Future<void>.delayed(Duration.zero);

      final second = AppSettings();
      await second.load();
      expect(second.irohEnabled, isTrue);
      expect(second.irohRelayMode, 'custom');
      expect(second.irohRelayUrl, 'https://relay.example.com');
    });

    test('falls back to ap when the stored mode is unknown', () async {
      SharedPreferences.setMockInitialValues({
        'dsh.settings':
            '{"irohEnabled":true,"irohRelayMode":"public","irohRelayUrl":"x"}',
      });
      final settings = AppSettings();
      await settings.load();
      expect(settings.irohEnabled, isTrue);
      expect(settings.irohRelayMode, 'ap');
    });
  });
}

/// 真实配置码用 url-safe base64（无填充）；decodeDsh1 会自己补 `=`。
String _b64Url(String text) =>
    base64Url.encode(utf8.encode(text)).replaceAll('=', '');
