// 2026-12-21：点「连接虚拟网」连上拿到 IP 后自动跳回连接页的判定逻辑。
import 'package:dshchat/bridge/beyond_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('连接成功自动返回连接页判定', () {
    test('connected 且有 IP → 返回', () {
      expect(
        shouldReturnToConnectPage(const BeyondState(
          status: BeyondStatus.connected,
          tunnelIp: '100.64.0.52',
        )),
        isTrue,
      );
    });

    test('connected 但没 IP → 不返回', () {
      expect(
        shouldReturnToConnectPage(const BeyondState(
          status: BeyondStatus.connected,
        )),
        isFalse,
      );
    });

    test('失败态即便带旧 IP → 不返回（留在原页看错误）', () {
      expect(
        shouldReturnToConnectPage(const BeyondState(
          status: BeyondStatus.failed,
          tunnelIp: '100.64.0.52',
          error: '握手失败',
        )),
        isFalse,
      );
    });

    test('中间态带 IP → 不返回（连接过程 IP 已下发但会话未就绪）', () {
      for (final s in [
        BeyondStatus.authenticating,
        BeyondStatus.startingTun,
        BeyondStatus.connecting,
      ]) {
        expect(
          shouldReturnToConnectPage(BeyondState(
            status: s,
            tunnelIp: '100.64.0.52',
          )),
          isFalse,
          reason: '$s 不应触发跳转',
        );
      }
    });

    test('idle → 不返回', () {
      expect(
        shouldReturnToConnectPage(const BeyondState(status: BeyondStatus.idle)),
        isFalse,
      );
    });
  });
}
