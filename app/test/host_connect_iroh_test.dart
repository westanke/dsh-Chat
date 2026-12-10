/// 连接路径里 iroh 兜底两个判据的单测。
///
/// 钉住的是 2026-12-10 的现场：另一台电脑的桥只开了 iroh，会合点拿到地址后
/// 逐条直连全失败；此时**没有设备令牌**，唯一能走的路是用会合点的 ticket 起隧道
/// 在回环上自动配对。谁把这里改回「设置关着就不许用 iroh」，用户就又卡在
/// 「地址拿到了，但自动配对失败」。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/bridge/host_connect.dart';

void main() {
  group('canAutoPairOverIroh', () {
    test('有 ticket 且平台支持才允许（与设置开关无关）', () {
      expect(canAutoPairOverIroh('abc@1.2.3.4:4433', TargetPlatform.android), isTrue);
      expect(canAutoPairOverIroh('abc@1.2.3.4:4433', TargetPlatform.linux), isTrue);
      expect(canAutoPairOverIroh('abc@1.2.3.4:4433', TargetPlatform.ohos), isTrue);
    });

    test('空 ticket / 只有空白 / iOS 都不允许', () {
      expect(canAutoPairOverIroh(null, TargetPlatform.android), isFalse);
      expect(canAutoPairOverIroh('', TargetPlatform.android), isFalse);
      expect(canAutoPairOverIroh('   ', TargetPlatform.android), isFalse);
      expect(canAutoPairOverIroh('abc@1.2.3.4:4433', TargetPlatform.iOS), isFalse);
    });
  });

  group('shouldFallbackToIroh', () {
    test('设置关着、还没试过、有 ticket 才兜底', () {
      expect(
        shouldFallbackToIroh(
          settingEnabled: false,
          alreadyTried: false,
          ticket: 'abc@1.2.3.4:4433',
          platform: TargetPlatform.android,
        ),
        isTrue,
      );
    });

    test('设置开着时那条优先路径已经试过，不再重复', () {
      expect(
        shouldFallbackToIroh(
          settingEnabled: true,
          alreadyTried: false,
          ticket: 'abc@1.2.3.4:4433',
          platform: TargetPlatform.android,
        ),
        isFalse,
      );
      expect(
        shouldFallbackToIroh(
          settingEnabled: false,
          alreadyTried: true,
          ticket: 'abc@1.2.3.4:4433',
          platform: TargetPlatform.android,
        ),
        isFalse,
      );
    });

    test('没有 ticket 时不空转起隧道', () {
      expect(
        shouldFallbackToIroh(
          settingEnabled: false,
          alreadyTried: false,
          ticket: null,
          platform: TargetPlatform.android,
        ),
        isFalse,
      );
    });
  });
}
