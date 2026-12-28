// @ 目录多根拉取的逐根容错（issue-@目录逐根容错-20261228）。
// 授权根磁盘目录丢失时桥回 500，不能让单个失效根拖垮整个 @ 面板。
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/ui/composer.dart';
import 'package:flutter_test/flutter_test.dart';

const _roots = [
  GatewayRoot(id: 'r1', label: 'DS Bot'),
  GatewayRoot(id: 'r2', label: '手机会话'),
  GatewayRoot(id: 'r3', label: 'workspace'),
];

void main() {
  final gw = GatewayClient(baseUrl: 'http://127.0.0.1:3090')..token = 'test';

  test('一根 500、其余正常时返回其余根的条目', () async {
    final result = await fetchAtEntries(
      gw,
      _roots,
      '',
      (rootId, dir) async {
        if (rootId == 'r2') {
          throw RequestException('HTTP_500', 'internal server error');
        }
        return [GatewayEntry(name: '$rootId.txt', path: '$rootId.txt', kind: 'file')];
      },
    );
    expect(result.map((e) => e.name), ['DS Bot/r1.txt', 'workspace/r3.txt']);
  });

  test('全部根失败才向上抛，面板进入失败态', () async {
    await expectLater(
      fetchAtEntries(
        gw,
        _roots,
        '',
        (rootId, dir) async =>
            throw RequestException('HTTP_500', 'internal server error'),
      ),
      throwsA(isA<RequestException>()),
    );
  });

  test('单根正常时不加 label 前缀', () async {
    final result = await fetchAtEntries(
      gw,
      const [GatewayRoot(id: 'r1', label: 'DS Bot')],
      '',
      (rootId, dir) async =>
          [GatewayEntry(name: 'hello.md', path: 'hello.md', kind: 'file')],
    );
    expect(result.single.name, 'hello.md');
  });
}
