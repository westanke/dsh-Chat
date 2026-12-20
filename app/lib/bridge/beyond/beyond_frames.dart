/// 比扬云（BeyondNetwork）协议帧层：SMux 帧 + payload 加密封套。
///
/// 两层互不混淆，字节序也不同，是本文件最重要的纪律：
/// - SMux 层（xtaci/smux 的 Kotlin 移植）：8 字节头，**小端**。
///   `version(1)|command(1)|length(2)|streamId(4)|data`，version=1。
/// - payload 加密层：**长度大端**。
///   `magic(4)|ver(1)=2|cmd(1)|len(2)|nonce(12)|ciphertext+tag(16)`。
///
/// 无握手、无 TLS：TCP 连上直接发 SMux 帧。心跳 NOP 每 10 秒一次，
/// 写帧时距上次心跳超过 20 秒先补发一次（会话层负责调度）。
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

// ---------------------------------------------------------------------------
// SMux 常量
// ---------------------------------------------------------------------------

/// SMux 协议版本（固定为 1）。
const int kSmuxVersion = 1;

/// 建流。
const int kSmuxSyn = 0;

/// 关流。
const int kSmuxFin = 1;

/// 数据推送。
const int kSmuxPsh = 2;

/// 心跳（空帧，streamId=0，length=0）。
const int kSmuxNop = 3;

/// SMux 帧头字节数。
const int kSmuxHeaderSize = 8;

/// Java 有符号 short 的正数上限：单帧载荷最多 32767 字节。
const int kSmuxMaxPayload = 32767;

// ---------------------------------------------------------------------------
// payload 加密封套常量
// ---------------------------------------------------------------------------

/// magic 四字节：hex `98 65 32 12`（无符号，直接写十进制）。
const int kBeyondMagic0 = 0x98;
const int kBeyondMagic1 = 0x65;
const int kBeyondMagic2 = 0x32;
const int kBeyondMagic3 = 0x12;

/// payload 封套版本。
const int kBeyondPayloadVersion = 2;

/// 握手命令。
const int kBeyondCmdHandshake = 1;

/// 数据命令。
const int kBeyondCmdData = 2;

/// ChaCha20-Poly1305 的 nonce 长度。
const int kBeyondNonceLength = 12;

/// Poly1305 tag 长度。
const int kBeyondTagLength = 16;

/// payload 封套头长度（`magic(4)|ver(1)|cmd(1)|len(2)`）。
const int kBeyondPayloadHeaderSize = 8;

/// 解码结果：[cmd] 是 payload 封套里的命令，[plain] 是解密后的明文。
///
/// 当 [decodeBeyondPayload] 不传 key 时，[plain] 为载荷原文
/// （`nonce|ciphertext|tag`），仅供拆包/调试；会话层始终传 key 拿明文。
typedef DecodedBeyondPayload = ({int cmd, Uint8List plain});

/// 一条 SMux 帧。
class SmuxFrame {
  const SmuxFrame({
    required this.version,
    required this.command,
    required this.streamId,
    required this.data,
  });

  final int version;
  final int command;
  final int streamId;
  final Uint8List data;

  /// 按小端编码成线上字节；载荷超过 [kSmuxMaxPayload] 抛 [ArgumentError]。
  Uint8List toBytes() {
    if (data.length > kSmuxMaxPayload) {
      throw ArgumentError.value(
        data.length,
        'data',
        'SMux 单帧载荷不能超过 $kSmuxMaxPayload 字节',
      );
    }
    final out = Uint8List(kSmuxHeaderSize + data.length);
    final view = ByteData.sublistView(out);
    view.setUint8(0, version);
    view.setUint8(1, command);
    view.setUint16(2, data.length, Endian.little);
    view.setUint32(4, streamId, Endian.little);
    out.setRange(kSmuxHeaderSize, out.length, data);
    return out;
  }

  /// 从线上字节解析；版本、长度、命令不合法返回 null（不抛）。
  static SmuxFrame? tryFromBytes(Uint8List raw) {
    if (raw.length < kSmuxHeaderSize) return null;
    final view = ByteData.sublistView(raw);
    if (view.getUint8(0) != kSmuxVersion) return null;
    final length = view.getUint16(2, Endian.little);
    if (length > kSmuxMaxPayload) return null;
    if (raw.length != kSmuxHeaderSize + length) return null;
    return SmuxFrame(
      version: view.getUint8(0),
      command: view.getUint8(1),
      streamId: view.getUint32(4, Endian.little),
      data: Uint8List.sublistView(raw, kSmuxHeaderSize),
    );
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        'command': command,
        'streamId': streamId,
        'data': base64.encode(data),
      };

  factory SmuxFrame.fromJson(Map<String, dynamic> json) {
    final raw = json['data'];
    late final Uint8List data;
    if (raw is String) {
      data = Uint8List.fromList(base64.decode(raw));
    } else if (raw is List) {
      data = Uint8List.fromList(raw.cast<int>());
    } else {
      data = Uint8List(0);
    }
    return SmuxFrame(
      version: (json['version'] as num?)?.toInt() ?? kSmuxVersion,
      command: (json['command'] as num?)?.toInt() ?? kSmuxPsh,
      streamId: (json['streamId'] as num?)?.toInt() ?? 0,
      data: data,
    );
  }
}

/// 同步 ChaCha20-Poly1305（cryptography 的 Dart 实现，无平台插件依赖）。
final DartChacha20 _chacha = DartChacha20.poly1305Aead();

/// 生成一个随机 12 字节 nonce。
Uint8List beyondRandomNonce() {
  final random = Random.secure();
  return Uint8List.fromList(
    List<int>.generate(kBeyondNonceLength, (_) => random.nextInt(256)),
  );
}

/// 加密并封装 payload 封套。
///
/// [key] 必须恰好 32 字节（握手 key 是 nodeCipher 的 UTF-8，数据 key 派生自
/// cipher/clusterId/token/networkIp）；[nonce] 必须恰好 12 字节。
Uint8List encodeBeyondPayload({
  required Uint8List plain,
  required Uint8List key,
  required int cmd,
  required Uint8List nonce,
}) {
  if (key.length != 32) {
    throw ArgumentError.value(key.length, 'key', 'ChaCha20 key 必须 32 字节');
  }
  if (nonce.length != kBeyondNonceLength) {
    throw ArgumentError.value(
      nonce.length,
      'nonce',
      'ChaCha20 nonce 必须 12 字节',
    );
  }
  final box = _chacha.encryptSync(
    plain,
    secretKey: SecretKeyData(key),
    nonce: nonce,
  );
  final cipherText = Uint8List.fromList(box.cipherText);
  final tag = Uint8List.fromList(box.mac.bytes);
  // len = nonce(12) + 密文长度（含末尾 16B tag），**不含 8B 头**。
  final bodyLength = nonce.length + cipherText.length + tag.length;
  if (bodyLength > 0xffff) {
    throw ArgumentError.value(bodyLength, 'plain', 'payload 封套长度超过 65535');
  }
  final out = Uint8List(kBeyondPayloadHeaderSize + bodyLength);
  out[0] = kBeyondMagic0;
  out[1] = kBeyondMagic1;
  out[2] = kBeyondMagic2;
  out[3] = kBeyondMagic3;
  out[4] = kBeyondPayloadVersion;
  out[5] = cmd;
  ByteData.sublistView(out).setUint16(6, bodyLength, Endian.big);
  out.setRange(8, 20, nonce);
  out.setRange(20, 20 + cipherText.length, cipherText);
  out.setRange(20 + cipherText.length, out.length, tag);
  return out;
}

/// 解包并（在传 [key] 时）解密 payload 封套。
///
/// 校验 magic/version/len，tag 错误会抛 [SecretBoxAuthenticationError] 的
/// 上层异常（由会话层 catch 后转事件）。
DecodedBeyondPayload decodeBeyondPayload(Uint8List raw, {Uint8List? key}) {
  final min = kBeyondPayloadHeaderSize + kBeyondNonceLength + kBeyondTagLength;
  if (raw.length < min) {
    throw const FormatException('payload 封套太短');
  }
  if (raw[0] != kBeyondMagic0 ||
      raw[1] != kBeyondMagic1 ||
      raw[2] != kBeyondMagic2 ||
      raw[3] != kBeyondMagic3) {
    throw const FormatException('payload 封套 magic 不符');
  }
  if (raw[4] != kBeyondPayloadVersion) {
    throw const FormatException('payload 封套版本不符');
  }
  final length = ByteData.sublistView(raw).getUint16(6, Endian.big);
  if (length != raw.length - kBeyondPayloadHeaderSize) {
    throw const FormatException('payload 封套长度不符');
  }
  final cmd = raw[5];
  if (key == null) {
    return (cmd: cmd, plain: Uint8List.sublistView(raw, 8));
  }
  if (key.length != 32) {
    throw ArgumentError.value(key.length, 'key', 'ChaCha20 key 必须 32 字节');
  }
  final nonce = Uint8List.sublistView(raw, 8, 20);
  final body = Uint8List.sublistView(raw, 20);
  final cipherText = body.sublist(0, body.length - kBeyondTagLength);
  final tag = body.sublist(body.length - kBeyondTagLength);
  final plain = _chacha.decryptSync(
    SecretBox(cipherText, nonce: nonce, mac: Mac(tag)),
    secretKey: SecretKeyData(key),
  );
  return (cmd: cmd, plain: Uint8List.fromList(plain));
}

/// 派生数据 key：`UTF-8(cipher前5字符 + "#" + clusterId + "$" + token + "^" + networkIp)` 的前 32 字节。
///
/// 官方 Java 是 `arraycopy` 截取；不足 32 字节时抛 [ArgumentError]，不静默补零。
Uint8List deriveBeyondDataKey({
  required String cipher,
  required int clusterId,
  required String token,
  required String networkIp,
}) {
  if (cipher.length < 5) {
    throw ArgumentError.value(cipher, 'cipher', 'cipher 至少需要 5 个字符');
  }
  final source = utf8.encode(
    '${cipher.substring(0, 5)}#$clusterId\$$token^$networkIp',
  );
  if (source.length < 32) {
    throw ArgumentError.value(
      source.length,
      'cipher/clusterId/token/networkIp',
      '派生 key 不足 32 字节',
    );
  }
  return Uint8List.fromList(source.sublist(0, 32));
}

/// 登录密码：SHA-512 小写 hex，返回的 [Uint8List] 是这串 hex 的 UTF-8 字节。
Uint8List beyondSha512Hex(String password) {
  final digest = sha512.convert(utf8.encode(password));
  return Uint8List.fromList(utf8.encode(digest.toString()));
}

/// 握手 JSON：4 空格缩进、恰好 4 个字段、顺序固定、无尾随换行。
String beyondHandshakeJson({
  required String token,
  required String networkIp,
  required int clusterId,
}) {
  return '{\n'
      '    "identity": ${jsonEncode(token)},\n'
      '    "internal_ip": ${jsonEncode(networkIp)},\n'
      '    "cluster_id": $clusterId,\n'
      '    "email": ""\n'
      '}';
}
