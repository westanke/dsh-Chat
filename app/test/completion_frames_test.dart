import 'package:flutter_test/flutter_test.dart';
import 'package:dshchat/bridge/completion_frames.dart';
import 'package:dshchat/bridge/gateway.dart';

void main() {
  group('CompletionFrames 动词白名单与模型', () {
    test('RelayRoute.fromJson 解析数据化候选线路', () {
      final r = RelayRoute.fromJson(const {
        'url': 'http://127.0.0.1:3090',
        'name': 'loopback',
        'transport': 'http',
      });
      expect(r.url, 'http://127.0.0.1:3090');
      expect(r.name, 'loopback');
      expect(r.transport, 'http');
    });

    test('白名单拒绝任意操作名', () {
      // 不连网关，动词校验应先抛 ArgumentError。
      expect(() => fakeGateway().relayReadOnly('relay-enable'), throwsArgumentError);
      expect(() => fakeGateway().processDetail('shell-exec', 's1'), throwsArgumentError);
      expect(() => fakeGateway().skillFrame('unknown', const {}), throwsArgumentError);
      expect(() => fakeGateway().channelsReadOnly('credential-read'), throwsArgumentError);
    });

    test('processDetail / subagentInterrupt 拒绝空 sessionId', () {
      expect(() => fakeGateway().processDetail('session-step', ''), throwsArgumentError);
      expect(() => fakeGateway().subagentInterrupt(''), throwsArgumentError);
      expect(() => fakeGateway().references('', 'abc'), throwsArgumentError);
    });
  });
}

/// 只用于触发动词校验的桩：任何通过白名单的请求都会因未建连而失败，
/// 因此测试只验证「非法动词在发帧前就被本地拒绝」。
GatewayClient fakeGateway() => GatewayClient(baseUrl: 'http://127.0.0.1:1');
