/// 二进制 WS 帧的编解码（桥 `src/host/binary-framing.ts` 的 Dart 对照实现）。
///
/// 帧头 64 字节（大端）：
///
/// ```
///  0..4   magic      'DSHB'
///  4      version    1
///  5      kind       1=上传块 2=下载块 3=消息增量 4=图片块
///  6      flags      bit0=eof
///  7      reserved   0
///  8..16  sequence   每连接单调递增，从 1 开始
/// 16..20  index      块序号，从 0 开始
/// 20..24  count      块总数（0 = 未知）
/// 24..28  total      逻辑消息总字节（0 = 未知）
/// 28..32  size       本块载荷字节数
/// 32..48  id         16 字节：transferId/uploadId 的 UUID 十六进制（无连字符）
/// 48..56  offset     逻辑消息内的字节偏移
/// 56..64  reserved   0
/// ```
///
/// 事实来源：dsh-remote-bridge `src/host/binary-framing.ts`（2026-12-03）。
/// 解码校验与桥同口径：魔数、版本、flags、reserved、帧长与 size 一致、id 是 16 字节 UUID。
library;

import 'dart:convert';
import 'dart:typed_data';

import '../design/l10n.dart';

/// 帧头长度（字节）。
const int kBinaryHeaderBytes = 64;

/// 魔数。
const String kBinaryMagic = 'DSHB';

/// 当前协议版本。
const int kBinaryVersion = 1;

/// 帧类型：上传块。
const int kBinaryKindUpload = 1;

/// 帧类型：下载块。
const int kBinaryKindDownload = 2;

/// 帧类型：消息增量块。
const int kBinaryKindDelta = 3;

/// 帧类型：图片块。
const int kBinaryKindImage = 4;

/// flags 位：末块。
const int _binaryFlagEof = 0x01;

/// 消息增量块的载荷前缀分隔符（NUL）。
const String _deltaSeparator = '\u0000';

/// 一个二进制帧的解码结果。
class BinaryChunk {
  const BinaryChunk({
    required this.kind,
    required this.eof,
    required this.sequence,
    required this.index,
    required this.count,
    required this.total,
    required this.size,
    required this.id,
    required this.offset,
    required this.payload,
  });

  final int kind;
  final bool eof;
  final int sequence;
  final int index;
  final int count;
  final int total;
  final int size;

  /// 归属的传输标识（UUID 字符串，形如 `8-4-4-4-12`）。
  final String id;
  final int offset;
  final Uint8List payload;

  bool get isUpload => kind == kBinaryKindUpload;
  bool get isDownload => kind == kBinaryKindDownload;
  bool get isDelta => kind == kBinaryKindDelta;
  bool get isImage => kind == kBinaryKindImage;
}

/// 解码失败的原因（不回显原始字节，避免把二进制噪声灌进日志）。
enum BinaryDecodeError {
  tooShort,
  badMagic,
  badVersion,
  badFlags,
  badReserved,
  sizeMismatch,
}

/// 解码结果：要么拿到块，要么拿到错误码。
sealed class BinaryDecodeResult {
  const BinaryDecodeResult();
}

class BinaryDecodeOk extends BinaryDecodeResult {
  const BinaryDecodeOk(this.chunk);
  final BinaryChunk chunk;
}

class BinaryDecodeFail extends BinaryDecodeResult {
  const BinaryDecodeFail(this.error);
  final BinaryDecodeError error;
}

/// 解析一个二进制帧。
BinaryDecodeResult decodeBinaryChunk(Uint8List raw) {
  if (raw.length < kBinaryHeaderBytes) {
    return const BinaryDecodeFail(BinaryDecodeError.tooShort);
  }
  final view = ByteData.sublistView(raw);
  if (String.fromCharCodes(raw.sublist(0, 4)) != kBinaryMagic) {
    return const BinaryDecodeFail(BinaryDecodeError.badMagic);
  }
  if (view.getUint8(4) != kBinaryVersion) {
    return const BinaryDecodeFail(BinaryDecodeError.badVersion);
  }
  final flags = view.getUint8(6);
  if ((flags & ~_binaryFlagEof) != 0) {
    return const BinaryDecodeFail(BinaryDecodeError.badFlags);
  }
  if (view.getUint8(7) != 0) {
    return const BinaryDecodeFail(BinaryDecodeError.badReserved);
  }
  final size = view.getUint32(28);
  if (raw.length != kBinaryHeaderBytes + size) {
    return const BinaryDecodeFail(BinaryDecodeError.sizeMismatch);
  }
  // id 是 16 字节原始 UUID，任意字节都能拼出合法 UUID（桥不校验版本位），
  // 所以这里没有「id 非法」这种失败分支——曾经写过的 badId 判断恒不成立，已删。
  final idBytes = raw.sublist(32, 48);
  return BinaryDecodeOk(
    BinaryChunk(
      kind: view.getUint8(5),
      eof: (flags & _binaryFlagEof) != 0,
      sequence: view.getUint64(8),
      index: view.getUint32(16),
      count: view.getUint32(20),
      total: view.getUint32(24),
      size: size,
      id: bytesToUuid(idBytes),
      offset: view.getUint64(48),
      payload: Uint8List.sublistView(raw, kBinaryHeaderBytes),
    ),
  );
}

/// 编码一个二进制块（上传/下载/图片通用）。
///
/// [sequence] 由调用方给（每连接单调递增）；[index]/[count]/[total] 流式上传可给 0。
Uint8List encodeBinaryChunk(
  int kind,
  String id,
  List<int> payload, {
  required int sequence,
  int index = 0,
  int count = 0,
  int total = 0,
  int offset = 0,
  bool eof = false,
}) {
  final body = Uint8List.fromList(payload);
  final out = Uint8List(kBinaryHeaderBytes + body.length);
  final view = ByteData.sublistView(out);
  out.setRange(0, 4, ascii.encode(kBinaryMagic));
  view.setUint8(4, kBinaryVersion);
  view.setUint8(5, kind);
  view.setUint8(6, eof ? _binaryFlagEof : 0);
  view.setUint8(7, 0);
  view.setUint64(8, sequence);
  view.setUint32(16, index);
  view.setUint32(20, count);
  view.setUint32(24, total);
  view.setUint32(28, body.length);
  out.setRange(32, 48, uuidToBytes(id));
  view.setUint64(48, offset);
  out.setRange(kBinaryHeaderBytes, out.length, body);
  return out;
}

/// 消息增量块的元信息（与 `chat.message.delta` 的 data 同名字段）。
class BinaryDeltaMeta {
  const BinaryDeltaMeta({
    required this.sessionId,
    required this.index,
    required this.turn,
    required this.step,
    required this.kind,
  });

  final String sessionId;
  final int index;
  final int turn;
  final int step;
  final String kind;
}

/// 编码一个消息增量块（载荷自带前缀，自包含）。
///
/// 载荷布局：`utf8(sessionId) NUL utf8(kind) NUL utf8(index) NUL utf8(turn) NUL utf8(step) NUL 正文`。
Uint8List encodeBinaryDelta(
  BinaryDeltaMeta meta,
  String text, {
  required int sequence,
}) {
  final prefix = utf8.encode(
    [
      meta.sessionId,
      meta.kind,
      '${meta.index}',
      '${meta.turn}',
      '${meta.step}',
    ].join(_deltaSeparator),
  );
  final body = utf8.encode(text);
  final payload = Uint8List(prefix.length + 1 + body.length);
  payload.setRange(0, prefix.length, prefix);
  payload[prefix.length] = 0;
  payload.setRange(prefix.length + 1, payload.length, body);
  return encodeBinaryChunk(
    kBinaryKindDelta,
    _zeroUuid,
    payload,
    sequence: sequence,
  );
}

/// 解出消息增量块的元信息与正文；载荷形状不对返回 null。
({BinaryDeltaMeta meta, String text})? decodeBinaryDelta(List<int> payload) {
  final bytes = payload is Uint8List ? payload : Uint8List.fromList(payload);
  final fields = <String>[];
  var start = 0;
  var bodyAt = -1;
  for (;;) {
    final at = _indexOfZero(bytes, start);
    if (at < 0) return null;
    fields.add(utf8.decode(bytes.sublist(start, at), allowMalformed: true));
    start = at + 1;
    if (fields.length == 5) {
      bodyAt = start;
      break;
    }
  }
  if (bodyAt < 0) return null;
  final index = int.tryParse(fields[2]);
  final turn = int.tryParse(fields[3]);
  final step = int.tryParse(fields[4]);
  if (index == null || turn == null || step == null) return null;
  return (
    meta: BinaryDeltaMeta(
      sessionId: fields[0],
      index: index,
      turn: turn,
      step: step,
      kind: fields[1].isEmpty ? 'text' : fields[1],
    ),
    text: utf8.decode(bytes.sublist(bodyAt), allowMalformed: true),
  );
}

/// UUID 字符串（36 字符）→ 16 字节原始 id。
Uint8List uuidToBytes(String id) {
  final hex = id.replaceAll('-', '');
  if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(hex)) {
    throw ArgumentError.value(id, 'id', L10n.tr('bridge-net.s65'));
  }
  final out = Uint8List(16);
  for (var i = 0; i < 16; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

/// 16 字节原始 id → UUID 字符串（36 字符，小写）。
String bytesToUuid(List<int> bytes) {
  final hex = _hexOf(bytes);
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20, 32)}';
}

/// 全零 id（桥的增量块不带传输 id，用它占位）。
final String _zeroUuid = '00000000-0000-0000-0000-000000000000';

String _hexOf(List<int> bytes) {
  final sb = StringBuffer();
  for (final b in bytes) {
    sb.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

int _indexOfZero(Uint8List bytes, int from) {
  for (var i = from; i < bytes.length; i++) {
    if (bytes[i] == 0) return i;
  }
  return -1;
}
