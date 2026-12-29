import 'package:dshchat/bridge/kernel_compat.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('compareVersions', () {
    test('三段数值比较', () {
      expect(compareVersions('2.28.0', '2.29.0'), lessThan(0));
      expect(compareVersions('2.29.0', '2.28.0'), greaterThan(0));
      expect(compareVersions('2.29.0', '2.29.0'), 0);
      expect(compareVersions('2.9.0', '2.10.0'), lessThan(0));
      expect(compareVersions('3', '2.99.99'), greaterThan(0));
    });

    test('构建元数据不参与比较', () {
      expect(compareVersions('2.19.0+3', '2.19.0'), 0);
      expect(compareVersions('2.19.0+99', '2.20.0'), lessThan(0));
    });

    test('预发布小于同号正式版', () {
      expect(compareVersions('0.3.0-rc.1', '0.3.0'), lessThan(0));
      expect(compareVersions('0.3.0', '0.3.0-rc.1'), greaterThan(0));
    });

    test('预发布之间逐段比较', () {
      expect(compareVersions('0.3.0-rc.1', '0.3.0-rc.2'), lessThan(0));
      expect(compareVersions('0.3.0-rc.2', '0.3.0-rc.10'), lessThan(0)); // 数值段不是字典序
      expect(compareVersions('0.3.0-beta', '0.3.0-rc'), lessThan(0)); // beta < rc
      expect(compareVersions('0.3.0-alpha.1', '0.3.0-alpha'), greaterThan(0));
    });

    test('数字段小于非数字段', () {
      expect(compareVersions('1.0.0-1', '1.0.0-alpha'), lessThan(0));
    });

    test('脏值不炸', () {
      expect(compareVersions('', ''), 0);
      expect(compareVersions('x.y.z', '0.0.0'), 0);
    });
  });

  group('kernelTooOldForBridge', () {
    test('内核 0.2.x + 桥 2.29.0 → 命中', () {
      expect(kernelTooOldForBridge(kernel: '0.2.2-rc.5', bridge: '2.29.0'), isTrue);
      expect(kernelTooOldForBridge(kernel: '0.2.0', bridge: '2.30.1'), isTrue);
    });

    test('内核 0.3.0-rc.1 + 桥 2.29.0 → 不命中', () {
      expect(kernelTooOldForBridge(kernel: '0.3.0-rc.1', bridge: '2.29.0'), isFalse);
      expect(kernelTooOldForBridge(kernel: '0.3.0', bridge: '2.29.0'), isFalse);
      expect(kernelTooOldForBridge(kernel: '0.4.1', bridge: '2.31.0'), isFalse);
    });

    test('桥还停在 2.28.0 → 不命中（内核 0.2.x 本来就该配它）', () {
      expect(kernelTooOldForBridge(kernel: '0.2.2-rc.5', bridge: '2.28.0'), isFalse);
      expect(kernelTooOldForBridge(kernel: '0.2.2-rc.5', bridge: '2.27.1'), isFalse);
    });

    test('任一版本未知 → 不命中（不误报）', () {
      expect(kernelTooOldForBridge(kernel: '', bridge: '2.29.0'), isFalse);
      expect(kernelTooOldForBridge(kernel: '0.2.2-rc.5', bridge: ''), isFalse);
      expect(kernelTooOldForBridge(kernel: '  ', bridge: '2.29.0'), isFalse);
    });

    test('常量与桥仓口径一致', () {
      expect(firstBridgeRequiringKernel03, '2.29.0');
      expect(lastBridgeForKernel02, '2.28.0');
      expect(minKernelForBridge229, '0.3.0-rc.1');
    });
  });

  group('kernelTooNewForBridge', () {
    test('内核 0.4.0-rc.1 + 桥 4.5.1（旧门槛 <0.4.0）→ 命中', () {
      expect(kernelTooNewForBridge(kernel: '0.4.0-rc.1', bridge: '4.5.1'), isTrue);
      expect(kernelTooNewForBridge(kernel: '0.4.0', bridge: '4.5.0'), isTrue);
      expect(kernelTooNewForBridge(kernel: '0.4.0-rc.1', bridge: '2.31.0'), isTrue);
    });

    test('桥 4.5.2 放宽门槛后 → 不命中', () {
      expect(kernelTooNewForBridge(kernel: '0.4.0-rc.1', bridge: '4.5.2'), isFalse);
      expect(kernelTooNewForBridge(kernel: '0.4.0', bridge: '4.6.0'), isFalse);
      expect(kernelTooNewForBridge(kernel: '0.3.0-rc.1', bridge: '4.5.1'), isFalse);
    });

    test('任一版本未知 → 不命中（不误报）', () {
      expect(kernelTooNewForBridge(kernel: '', bridge: '4.5.1'), isFalse);
      expect(kernelTooNewForBridge(kernel: '0.4.0-rc.1', bridge: ''), isFalse);
    });

    test('常量与桥仓口径一致', () {
      expect(firstBridgeSupportingKernel04, '4.5.2');
      expect(minKernelForBridge452, '0.4.0-rc.1');
    });
  });
}
