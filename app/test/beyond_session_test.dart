/// 比扬云会话层回归：TUN 读到的 IP 包必须有去程（TUN → 网关）。
///
/// 真机 2026-12-20「有 100.64 地址但桥流量没走虚拟网」根因：`sendIpPacket`
/// 定义了却无人调用、`tun.packets` 没有订阅者 —— 网关→TUN 有回程，TUN→网关
/// 没有去程，任何经虚拟网的 TCP 握手都在 TUN 里被丢弃、探活超时。
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dshchat/bridge/beyond/beyond_api.dart';
import 'package:dshchat/bridge/beyond/beyond_frames.dart';
import 'package:dshchat/bridge/beyond/beyond_session.dart';
import 'package:dshchat/bridge/beyond/beyond_tun.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeTun extends BeyondTunChannel {
  FakeTun() : super();

  final StreamController<Uint8List> _packets =
      StreamController<Uint8List>.broadcast();

  void push(Uint8List packet) => _packets.add(packet);

  @override
  Stream<Uint8List> get packets => _packets.stream;

  @override
  Future<bool> prepare() async => true;

  @override
  Future<bool> start(BeyondNetwork net) async => true;

  @override
  Future<bool> write(Uint8List packet) async => true;

  @override
  Future<bool> stop() async => true;

  @override
  void dispose() => _packets.close();
}

List<SmuxFrame> _frames(Uint8List bytes) {
  final out = <SmuxFrame>[];
  var offset = 0;
  while (offset + kSmuxHeaderSize <= bytes.length) {
    final length = ByteData.sublistView(bytes, offset, offset + kSmuxHeaderSize)
        .getUint16(2, Endian.little);
    final total = kSmuxHeaderSize + length;
    if (total > bytes.length - offset) break;
    final frame = SmuxFrame.tryFromBytes(
      Uint8List.sublistView(bytes, offset, offset + total),
    );
    if (frame != null) out.add(frame);
    offset += total;
  }
  return out;
}

void main() {
  test('TUN 读到的 IP 包加密后发往网关，断开后不再转发', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final received = <int>[];
    server.listen((socket) => socket.listen(received.addAll));

    final tun = FakeTun();
    const cipher = '0123456789abcdef0123456789abcdef';
    const token = 'beyond-token-for-test';
    const networkIp = '100.64.0.40';
    const clusterId = 7;
    final session = BeyondSession(tun);
    final params = BeyondSessionParams(
      token: token,
      cipher: cipher,
      networkIp: networkIp,
      clusterId: clusterId,
      host: '127.0.0.1',
      port: server.port,
      network: BeyondNetwork(
        ip: networkIp,
        mask: '16',
        gateway: '100.64.0.1',
        routes: const [],
        dns: const [],
        clusterId: clusterId,
        mtu: 1432,
      ),
    );

    await session.connect(params);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    received.clear(); // 丢掉握手帧，只验数据帧

    final packet = Uint8List.fromList(
      List<int>.generate(40, (i) => (i * 7 + 3) & 0xff),
    );
    tun.push(packet);
    for (var i = 0; i < 50 && received.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    final dataFrames = _frames(Uint8List.fromList(received)).where(
      (f) =>
          f.command == kSmuxPsh &&
          f.data.length > 5 &&
          f.data[5] == kBeyondCmdData,
    );
    expect(dataFrames, isNotEmpty, reason: 'TUN 去程不能被丢弃');
    final decoded = decodeBeyondPayload(
      dataFrames.first.data,
      key: deriveBeyondDataKey(
        cipher: cipher,
        clusterId: clusterId,
        token: token,
        networkIp: networkIp,
      ),
    );
    expect(decoded.plain, packet);

    await session.disconnect();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final afterDisconnect = received.length;
    tun.push(packet);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(received.length, afterDisconnect, reason: '断开后订阅必须取消');

    tun.dispose();
    await server.close();
  });
}
