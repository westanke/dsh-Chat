/// 比扬云协议层单测：SMux 小端帧、payload 大端封套、ChaCha20 往返、
/// key 派生黄金向量、握手 JSON 精确格式与四个模型的 JSON round-trip。
///
/// 守的是「与官方字节级一致」，不只是「往返自洽」——头/长度写错也能自洽通过，
/// 所以这里同时给手算黄金向量。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dshchat/bridge/beyond/beyond_api.dart';
import 'package:dshchat/bridge/beyond/beyond_frames.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _u8(List<int> bytes) => Uint8List.fromList(bytes);

void main() {
  group('SMux 帧', () {
    test('小端黄金向量：version=1 cmd=PSH streamId=3 data=DEADBEEF', () {
      final frame = SmuxFrame(
        version: 1,
        command: kSmuxPsh,
        streamId: 3,
        data: _u8(<int>[0xde, 0xad, 0xbe, 0xef]),
      );
      expect(
        frame.toBytes(),
        _u8(<int>[1, 2, 4, 0, 3, 0, 0, 0, 0xde, 0xad, 0xbe, 0xef]),
      );
    });

    test('NOP 心跳帧黄金向量', () {
      final frame = SmuxFrame(
        version: kSmuxVersion,
        command: kSmuxNop,
        streamId: 0,
        data: Uint8List(0),
      );
      expect(frame.toBytes(), _u8(<int>[1, 3, 0, 0, 0, 0, 0, 0]));
    });

    test('toBytes → tryFromBytes 往返字段一致', () {
      final original = SmuxFrame(
        version: kSmuxVersion,
        command: kSmuxPsh,
        streamId: 11,
        data: _u8(List<int>.generate(300, (i) => i % 256)),
      );
      final decoded = SmuxFrame.tryFromBytes(original.toBytes());
      expect(decoded, isNotNull);
      expect(decoded!.version, original.version);
      expect(decoded.command, original.command);
      expect(decoded.streamId, original.streamId);
      expect(decoded.data, original.data);
    });

    test('载荷超 32767 字节抛异常', () {
      final frame = SmuxFrame(
        version: kSmuxVersion,
        command: kSmuxPsh,
        streamId: 3,
        data: Uint8List(kSmuxMaxPayload + 1),
      );
      expect(frame.toBytes, throwsA(isA<ArgumentError>()));
    });

    test('非法长度/版本/截断返回 null', () {
      expect(SmuxFrame.tryFromBytes(Uint8List(4)), isNull);
      final bad = _u8(<int>[1, 2, 9, 0, 0, 0, 0, 0]);
      expect(SmuxFrame.tryFromBytes(bad), isNull);
      final badVersion = _u8(<int>[9, 2, 0, 0, 0, 0, 0, 0]);
      expect(SmuxFrame.tryFromBytes(badVersion), isNull);
    });
  });

  group('payload 封套', () {
    final key = _u8(List<int>.generate(32, (i) => i));
    final nonce = _u8(List<int>.generate(12, (i) => i + 100));

    test('encode → decode 往返，cmd 与明文一致', () {
      final plain = utf8.encode('比扬云 hello smux');
      final raw = encodeBeyondPayload(
        plain: _u8(plain),
        key: key,
        cmd: kBeyondCmdData,
        nonce: nonce,
      );
      expect(raw[0], 0x98);
      expect(raw[1], 0x65);
      expect(raw[2], 0x32);
      expect(raw[3], 0x12);
      expect(raw[4], 2);
      expect(raw[5], kBeyondCmdData);
      // len 是大端：12 nonce + 16 tag + 明文长度。
      expect(ByteData.sublistView(raw).getUint16(6, Endian.big), raw.length - 8);
      expect(Uint8List.sublistView(raw, 8, 20), nonce);
      final decoded = decodeBeyondPayload(raw, key: key);
      expect(decoded.cmd, kBeyondCmdData);
      expect(decoded.plain, _u8(plain));
    });

    test('握手 cmd 往返', () {
      final plain = utf8.encode(beyondHandshakeJson(
        token: 't',
        networkIp: '10.0.0.2',
        clusterId: 7,
      ));
      final raw = encodeBeyondPayload(
        plain: _u8(plain),
        key: key,
        cmd: kBeyondCmdHandshake,
        nonce: nonce,
      );
      final decoded = decodeBeyondPayload(raw, key: key);
      expect(decoded.cmd, kBeyondCmdHandshake);
      expect(utf8.decode(decoded.plain), utf8.decode(plain));
    });

    test('ChaCha20 密文确实是随 nonce 变化的 authenticated encryption', () {
      final plain = _u8(<int>[1, 2, 3, 4, 5]);
      final otherNonce = _u8(List<int>.generate(12, (i) => i + 200));
      final a = encodeBeyondPayload(
        plain: plain,
        key: key,
        cmd: kBeyondCmdData,
        nonce: nonce,
      );
      final b = encodeBeyondPayload(
        plain: plain,
        key: key,
        cmd: kBeyondCmdData,
        nonce: otherNonce,
      );
      expect(a, isNot(b));
      expect(decodeBeyondPayload(b, key: key).plain, plain);
      // 篡改 tag 必须解不开。
      final tampered = Uint8List.fromList(a);
      tampered[tampered.length - 1] ^= 0xff;
      expect(() => decodeBeyondPayload(tampered, key: key), throwsA(anything));
    });

    test('magic/版本/长度不符抛 FormatException', () {
      final raw = encodeBeyondPayload(
        plain: _u8(<int>[1]),
        key: key,
        cmd: kBeyondCmdData,
        nonce: nonce,
      );
      final badMagic = Uint8List.fromList(raw)..[0] = 0;
      final badVersion = Uint8List.fromList(raw)..[4] = 9;
      final badLen = Uint8List.fromList(raw);
      ByteData.sublistView(badLen).setUint16(6, 999, Endian.big);
      expect(
        () => decodeBeyondPayload(badMagic, key: key),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => decodeBeyondPayload(badVersion, key: key),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => decodeBeyondPayload(badLen, key: key),
        throwsA(isA<FormatException>()),
      );
    });

    test('key/nonce 长度非法抛 ArgumentError', () {
      expect(
        () => encodeBeyondPayload(
          plain: Uint8List(1),
          key: Uint8List(31),
          cmd: kBeyondCmdData,
          nonce: nonce,
        ),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => encodeBeyondPayload(
          plain: Uint8List(1),
          key: key,
          cmd: kBeyondCmdData,
          nonce: Uint8List(11),
        ),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('key 派生与握手格式', () {
    test('数据 key 黄金向量（手算固定输入的 UTF-8 前 32 字节）', () {
      final derived = deriveBeyondDataKey(
        cipher: 'abcdefghijklmnopqrstuvwx',
        clusterId: 12345,
        token: 'token1234567890abcdefghij',
        networkIp: '10.20.30.40',
      );
      expect(
        derived,
        _u8(<int>[
          0x61, 0x62, 0x63, 0x64, 0x65, 0x23, 0x31, 0x32, // abcde#12
          0x33, 0x34, 0x35, 0x24, 0x74, 0x6f, 0x6b, 0x65, // 345$toke
          0x6e, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, // n1234567
          0x38, 0x39, 0x30, 0x61, 0x62, 0x63, 0x64, 0x65, // 90abcde
        ]),
      );
    });

    test('不足 32 字节抛异常', () {
      expect(
        () => deriveBeyondDataKey(
          cipher: 'abcde',
          clusterId: 1,
          token: 'x',
          networkIp: '1.2.3.4',
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('握手 JSON 精确格式：4 空格缩进、4 字段、无尾随换行', () {
      expect(
        beyondHandshakeJson(
          token: 'my-token',
          networkIp: '100.64.0.2',
          clusterId: 42,
        ),
        '{\n'
        '    "identity": "my-token",\n'
        '    "internal_ip": "100.64.0.2",\n'
        '    "cluster_id": 42,\n'
        '    "email": ""\n'
        '}',
      );
    });

    test('SHA-512 小写 hex（密码 abc 的黄金向量）', () {
      expect(
        utf8.decode(beyondSha512Hex('abc')),
        'ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9'
        'eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4'
        '423643ce80e2a9ac94fa54ca49f',
      );
    });
  });

  group('token 提取', () {
    test('嵌套 JSON 字符串里的 token 也能取到', () {
      expect(beyondExtractToken({'data': '{"code":0,"token":"abc123"}'}), 'abc123');
      expect(beyondExtractToken({'data': {'access_token': 'xyz'}}), 'xyz');
      expect(beyondExtractToken({'token': 'direct'}), 'direct');
      expect(beyondExtractToken({'data': 'not json'}), isNull);
    });
  });

  group('JSON round-trip', () {
    test('SmuxFrame', () {
      final frame = SmuxFrame(
        version: kSmuxVersion,
        command: kSmuxPsh,
        streamId: 9,
        data: _u8(<int>[1, 2, 3, 255]),
      );
      final restored = SmuxFrame.fromJson(frame.toJson());
      expect(restored.version, frame.version);
      expect(restored.command, frame.command);
      expect(restored.streamId, frame.streamId);
      expect(restored.data, frame.data);
    });

    test('BeyondNetwork', () {
      final net = BeyondNetwork(
        ip: '100.64.0.2',
        mask: '255.192.0.0',
        gateway: '100.64.0.1',
        routes: const ['10.0.0.0/8'],
        dns: const ['114.114.114.114', '8.8.8.8'],
        clusterId: 5,
        mtu: 1400,
      );
      final restored = BeyondNetwork.fromJson(net.toJson());
      expect(restored.ip, net.ip);
      expect(restored.mask, net.mask);
      expect(restored.gateway, net.gateway);
      expect(restored.routes, net.routes);
      expect(restored.dns, net.dns);
      expect(restored.clusterId, net.clusterId);
      expect(restored.mtu, net.mtu);
    });

    test('BeyondNode', () {
      final node = BeyondNode(
        name: 'node-1',
        host: 'example.test',
        cipher: '0123456789abcdef0123456789abcdef',
        port: 31820,
      );
      final restored = BeyondNode.fromJson(node.toJson());
      expect(restored.name, node.name);
      expect(restored.host, node.host);
      expect(restored.cipher, node.cipher);
      expect(restored.port, node.port);
    });

    test('BeyondSessionParams', () {
      final params = BeyondSessionParams(
        token: 'tok',
        cipher: '0123456789abcdef0123456789abcdef',
        networkIp: '100.64.0.2',
        clusterId: 5,
        host: 'example.test',
        port: 31820,
        network: BeyondNetwork(
          ip: '100.64.0.2',
          mask: '255.192.0.0',
          gateway: '100.64.0.1',
          routes: const [],
          dns: const ['1.1.1.1'],
          clusterId: 5,
          mtu: 1400,
        ),
      );
      final restored = BeyondSessionParams.fromJson(params.toJson());
      expect(restored.token, params.token);
      expect(restored.cipher, params.cipher);
      expect(restored.networkIp, params.networkIp);
      expect(restored.clusterId, params.clusterId);
      expect(restored.host, params.host);
      expect(restored.port, params.port);
      expect(restored.network.ip, params.network.ip);
      expect(restored.network.dns, params.network.dns);
    });
  });
}
