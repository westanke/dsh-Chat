/// 回归：鸿蒙（无原生实现）端不得向未注册的 MethodChannel 发调用。
///
/// 真机实证（ICL-AL10 / 纯血鸿蒙 7.0，dsh-Chat 2.0.3+69）：hilog 每次连接都刷
/// `No registered handler for message` on `dsh/speech` 与 `dshchat/device_tools`。
/// 这两个原生通道只在 Android / iOS 实现；Dart 侧必须在通道层按平台 gate，
/// 否则 ohos 端发起注定落空的跨语言调用（describe/cancel/start/stop）。
///
/// 平台覆盖用 debugDefaultTargetPlatformOverride 模拟，不碰真机。
library;

import 'package:dshchat/bridge/device_tools_native.dart';
import 'package:dshchat/bridge/speech.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('dshchat/device_tools');
  const speechChannel = MethodChannel('dsh/speech');

  TargetPlatform? savedOverride;
  setUp(() {
    savedOverride = debugDefaultTargetPlatformOverride;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = savedOverride;
  });

  Future<int> countCalls(MethodChannel channel, Future<void> Function() body) async {
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls++;
      return null;
    });
    try {
      await body();
    } finally {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    }
    return calls;
  }

  group('DeviceToolsNative 在 ohos 降级，不发通道调用', () {
    test('describe/cancel/requestPermission 不触达 MethodChannel', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
      final native = DeviceToolsNative();

      final calls = await countCalls(methodChannel, () async {
        expect((await native.describe()).supported, isFalse);
        expect(await native.cancel('inv-x'), isFalse);
        expect(await native.requestPermission('calendar'), isFalse);
        await native.invoke(
          invocationId: 'inv-x',
          tool: 't',
          arguments: const <String, dynamic>{},
          timeoutMs: 1000,
        );
      });

      expect(calls, 0, reason: 'ohos 不应发起 dshchat/device_tools 调用');
    });

    test('events 是空流（不订阅 dshchat/device_tools/events）', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
      expect(DeviceToolsNative.platformSupported, isFalse);
      await expectLater(DeviceToolsNative().events, emitsDone);
    });
  });

  group('NativeSpeechRecorder 在 ohos 降级，不发通道调用', () {
    test('status/requestPermission 不触达，start/stop/cancel 抛不支持或直接返回', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
      final recorder = const NativeSpeechRecorder();

      final calls = await countCalls(speechChannel, () async {
        expect((await recorder.status()).supported, isFalse);
        expect(await recorder.requestPermission(), isFalse);
        expect(
          () => recorder.start(maxBytes: 1024),
          throwsA(isA<SpeechException>()),
        );
        expect(recorder.stop(), throwsA(isA<SpeechException>()));
        await recorder.cancel();
      });

      expect(calls, 0, reason: 'ohos 不应发起 dsh/speech 调用');
    });
  });

  group('Android 仍正常走通道（守卫没误伤）', () {
    test('describe 会触达 MethodChannel', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(DeviceToolsNative.platformSupported, isTrue);
      final native = DeviceToolsNative();

      final calls = await countCalls(methodChannel, () async {
        await native.describe();
      });

      expect(calls, 1);
    });
  });
}
