/// iOS 设备工具通道对齐（2026-12-28）的静态契约回归。
///
/// 本机 Linux 无 Xcode / Swift，不能编译 Swift 源码；本测试用文件与工程配置
/// 断言守住 Android ↔ iOS 通道契约，避免再次出现「Dart 声明支持、iOS 未注册」。
/// Swift 状态机本身的运行时契约见 `app/ios/Runner/DshDeviceToolsCoreTests.swift`
/// （macOS `swift test` / Xcode RunnerTests 执行）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final repoRoot = Directory.current.parent;
  final iosRunner = Directory.fromUri(
    repoRoot.uri.resolve('app/ios/Runner/'),
  );
  final pbxproj = File.fromUri(
    repoRoot.uri.resolve('app/ios/Runner.xcodeproj/project.pbxproj'),
  );
  final infoPlist = File.fromUri(iosRunner.uri.resolve('Info.plist'));

  String read(String name) => File.fromUri(iosRunner.uri.resolve(name)).readAsStringSync();

  group('iOS 设备工具通道文件与工程接线', () {
    test('四个 Swift 文件齐备且挂进 Xcode target', () {
      for (final name in [
        'DshDeviceToolsCore.swift',
        'DshDeviceToolsSupport.swift',
        'DshDeviceToolsChannel.swift',
        'DshDeviceToolsCoreTests.swift',
      ]) {
        expect(File.fromUri(iosRunner.uri.resolve(name)).existsSync(), isTrue,
            reason: '$name 缺失');
        expect(pbxproj.readAsStringSync(), contains(name),
            reason: '$name 未挂进 project.pbxproj');
      }
      final appDelegate = read('AppDelegate.swift');
      expect(appDelegate, contains('DshDeviceToolsChannel.register'));
    });

    test('通道名与 Android 一致', () {
      final channel = read('DshDeviceToolsChannel.swift');
      expect(channel, contains('"dshchat/device_tools"'));
      expect(channel, contains('"dshchat/device_tools/events"'));
      for (final method in ['"describe"', '"invoke"', '"cancel"', '"requestPermission"']) {
        expect(channel, contains('case $method:'), reason: 'iOS 缺 $method');
      }
    });

    test('结果字段与桥校验契约一致', () {
      final core = read('DshDeviceToolsCore.swift');
      expect(core, contains('"type": "result"'));
      expect(core, contains('"status": "success"'));
      expect(core, contains('"status": "failure"'));
      expect(core, contains('"errorCode"'));
      expect(core, contains('"type": "permission"'));
      expect(core, contains('"platform": platform'));

      final support = read('DshDeviceToolsSupport.swift');
      expect(support, contains('"mediaType": "image/jpeg"'));
      expect(support, contains('"width"'));
      expect(support, contains('"height"'));
      expect(support, contains('"data"'));
      expect(support, contains('photoMaxBytes = 65536'));
    });

    test('Info.plist 声明了设备工具所需权限用途', () {
      final plist = infoPlist.readAsStringSync();
      for (final key in [
        'NSCalendarsUsageDescription',
        'NSRemindersUsageDescription',
        'NSLocationWhenInUseUsageDescription',
        'NSPhotoLibraryUsageDescription',
        'NSAppleMusicUsageDescription',
      ]) {
        expect(plist, contains('<key>$key</key>'), reason: 'Info.plist 缺 $key');
      }
    });
  });

  group('iOS iroh 进程内静态库接线', () {
    test('Dart 平台门控与 FFI 入口已启用 iOS', () {
      final iroh = File.fromUri(repoRoot.uri.resolve('app/lib/bridge/iroh.dart'))
          .readAsStringSync();
      final native = File.fromUri(repoRoot.uri.resolve('app/lib/bridge/iroh_native.dart'))
          .readAsStringSync();
      final ffi = File.fromUri(repoRoot.uri.resolve('app/lib/bridge/iroh_ffi.dart'))
          .readAsStringSync();
      expect(iroh, contains('p == TargetPlatform.iOS'));
      expect(native, contains('defaultTargetPlatform == TargetPlatform.iOS'));
      expect(native, contains('startIrohInProcessFfi'));
      expect(ffi, contains('DynamicLibrary.process()'));
      expect(ffi, contains('iroh_serve_start'));
    });

    test('Xcode 静态库与构建脚本已接线', () {
      final pbx = pbxproj.readAsStringSync();
      expect(pbx, contains('libiroh_serve.a'));
      expect(pbx, contains('OTHER_LDFLAGS = ("\$(inherited)", "-ObjC")'));
      expect(
        File.fromUri(repoRoot.uri.resolve('scripts/build-iroh-ios.sh')).existsSync(),
        isTrue,
      );
      final workflow = File.fromUri(
        repoRoot.uri.resolve('.github/workflows/release.yml'),
      ).readAsStringSync();
      expect(workflow, contains('bash scripts/build-iroh-ios.sh'));
      expect(workflow, contains('IROH_CRATE_DIR='));
    });
  });
}
