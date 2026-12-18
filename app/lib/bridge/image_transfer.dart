/// 图片二进制传输（`image-binary-v1` + `binary-framing-v1`）。
///
/// 协议事实来源：bridge `src/host/ws-image-transfer.ts`（2026-12-03）。
///
/// 为什么要有这条通道：内核内联 prompt 的 base64 上限是整帧 1 MiB，超了客户端
/// 只能改走 REST 大消息通道（`gateway_rest.dart` 的 `restMessageLimitBytes`）。
/// 桥补了图片二进制通道之后，字节走 `BINARY_KIND_IMAGE=4` 的二进制帧，文本帧
/// 只做控制（open / finish / read），大图不必再进 JSON。
///
/// 五个请求帧与回复：
/// - `image-upload-open` {sessionId,name,mediaType,size,sha256}
///   → `image-upload-opened` {imageId,sessionId,name,mediaType,size,chunkBytes,maxBytes,idleTimeoutMs}
/// - 二进制块：kind=4、id=imageId、offset 必须**连续**（桥按偏移校验，不连续回
///   `image-upload-offset`）→ `image-upload-chunk-accepted` {imageId,sessionId,nextOffset}
/// - `image-upload-finish` {imageId} → `image-upload-completed`
///   {imageId,sessionId,name,mediaType,bytes,width?,height?,receiptId?,attachmentId?,sha256,fallback?}
/// - `image-upload-cancel` {imageId} → `image-upload-cancelled` {imageId}
/// - `image-download-open` {sessionId,attachmentId} → `image-download-opened`
///   → 二进制块 → `image-download-chunk` 文本帧给元信息（offset/bytes/nextOffset/eof）
///
/// **`fallback: 'inline-base64'`**：宿主不能流式收图时桥如实回这个，语义是
/// 「这次没走二进制，请客户端改回内联 base64」——不是错误，调用方必须按它回落，
/// 不能当失败展示。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

import '../design/l10n.dart';
import 'binary_frames.dart';
import 'capabilities.dart';
import 'gateway.dart';

/// 大图降级第二级：把图片重新编码成 JPEG（质量 [quality]，默认 80）。
///
/// 纯 Dart 实现，三端共用；PNG 透明通道在降级压缩时会丢失，属可接受代价。
/// 返回 null 表示解码失败，调用方应继续下一级（附件分片）。
Uint8List? compressImageForSend(Uint8List bytes, {int quality = 80}) {
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    return Uint8List.fromList(img.encodeJpg(decoded, quality: quality));
  } catch (_) {
    return null;
  }
}

/// 图片上传已完成的结果（桥 `image-upload-completed`）。
class ImageUploadCompleted {
  const ImageUploadCompleted({
    required this.imageId,
    required this.sessionId,
    required this.name,
    required this.mediaType,
    required this.bytes,
    required this.sha256,
    this.width,
    this.height,
    this.receiptId,
    this.attachmentId,
    this.fallback,
  });

  final String imageId;
  final String sessionId;
  final String name;
  final String mediaType;
  final int bytes;
  final String sha256;
  final int? width;
  final int? height;
  final String? receiptId;
  final String? attachmentId;

  /// 桥要求的回落方式（目前只有 `inline-base64`）。null = 二进制路径成功。
  final String? fallback;

  /// 宿主不支持流式收图：调用方要改走内联 base64。
  bool get needsInlineFallback => fallback == 'inline-base64';

  factory ImageUploadCompleted.fromJson(Map<String, dynamic> j) =>
      ImageUploadCompleted(
        imageId: (j['imageId'] ?? '') as String,
        sessionId: (j['sessionId'] ?? '') as String,
        name: (j['name'] ?? '') as String,
        mediaType: (j['mediaType'] ?? '') as String,
        bytes: j['bytes'] is int ? j['bytes'] as int : 0,
        sha256: (j['sha256'] ?? '') as String,
        width: j['width'] is int ? j['width'] as int : null,
        height: j['height'] is int ? j['height'] as int : null,
        receiptId: j['receiptId'] is String ? j['receiptId'] as String : null,
        attachmentId: j['attachmentId'] is String
            ? j['attachmentId'] as String
            : null,
        fallback: j['fallback'] is String ? j['fallback'] as String : null,
      );
}

/// 上传会话的开启结果（桥 `image-upload-opened`）。
class ImageUploadOpened {
  const ImageUploadOpened({
    required this.imageId,
    required this.sessionId,
    required this.name,
    required this.mediaType,
    required this.size,
    required this.chunkBytes,
    required this.maxBytes,
    required this.idleTimeoutMs,
  });

  final String imageId;
  final String sessionId;
  final String name;
  final String mediaType;
  final int size;

  /// 单块上限：二进制帧载荷不得超过它（桥按 `chunkBytes` 校验）。
  final int chunkBytes;
  final int maxBytes;

  /// 空闲超时：超过这个时长没有任何块进来，桥会丢弃这次上传。
  final int idleTimeoutMs;

  factory ImageUploadOpened.fromJson(Map<String, dynamic> j) =>
      ImageUploadOpened(
        imageId: (j['imageId'] ?? '') as String,
        sessionId: (j['sessionId'] ?? '') as String,
        name: (j['name'] ?? '') as String,
        mediaType: (j['mediaType'] ?? '') as String,
        size: j['size'] is int ? j['size'] as int : 0,
        chunkBytes: j['chunkBytes'] is int ? j['chunkBytes'] as int : 0,
        maxBytes: j['maxBytes'] is int ? j['maxBytes'] as int : 0,
        idleTimeoutMs: j['idleTimeoutMs'] is int
            ? j['idleTimeoutMs'] as int
            : 120000,
      );
}

/// 下载会话的开启结果（桥 `image-download-opened`）。
class ImageDownloadOpened {
  const ImageDownloadOpened({
    required this.imageId,
    required this.sessionId,
    required this.attachmentId,
    required this.mediaType,
    required this.size,
    required this.chunkBytes,
  });

  final String imageId;
  final String sessionId;
  final String attachmentId;
  final String mediaType;
  final int size;
  final int chunkBytes;

  factory ImageDownloadOpened.fromJson(Map<String, dynamic> j) =>
      ImageDownloadOpened(
        imageId: (j['imageId'] ?? '') as String,
        sessionId: (j['sessionId'] ?? '') as String,
        attachmentId: (j['attachmentId'] ?? '') as String,
        mediaType: (j['mediaType'] ?? '') as String,
        size: j['size'] is int ? j['size'] as int : 0,
        chunkBytes: j['chunkBytes'] is int ? j['chunkBytes'] as int : 0,
      );
}

/// 图片二进制传输入口。
///
/// 能力位双闸：`image-binary-v1`（帧存在）与 `binary-framing-v1`（能发二进制帧）。
/// 缺任何一个都直接抛 NOT_SUPPORTED，让调用方回落内联 base64——不试探性
/// 发帧（老桥会把二进制帧当坏帧丢掉，表现为一直等不到确认）。
extension ImageTransferFrames on GatewayClient {
  /// 是否支持二进制图片通道。
  bool get imageBinaryEnabled =>
      hasCapability(DsCapabilities.imageBinary) &&
      hasCapability(DsCapabilities.binaryFraming);

  /// 二进制上传一张图片。
  ///
  /// 顺序：open → 逐块发二进制 → finish。每块都等桥的
  /// `image-upload-chunk-accepted.nextOffset`，不一致就立刻失败（桥的偏移
  /// 校验是**连续**的，静默跳跃会把文件写坏）。
  ///
  /// [onProgress] 收到已发字节数（用于进度条；不要在里面做重活）。
  Future<ImageUploadCompleted> uploadImageBinary(
    Uint8List bytes, {
    required String sessionId,
    required String name,
    required String mediaType,
    void Function(int sent, int total)? onProgress,
  }) async {
    if (!imageBinaryEnabled) {
      throw RequestException('NOT_SUPPORTED', L10n.tr('bridge-core.s103'));
    }
    final digest = sha256.convert(bytes).toString();
    final opened = ImageUploadOpened.fromJson(
      await request('image-upload-open', {
        'sessionId': sessionId,
        'name': name,
        'mediaType': mediaType,
        'size': bytes.length,
        'sha256': digest,
      }),
    );
    if (opened.chunkBytes <= 0) {
      throw RequestException('BAD_REPLY', L10n.tr('bridge-core.s104'));
    }
    var offset = 0;
    while (offset < bytes.length) {
      final end = math.min(offset + opened.chunkBytes, bytes.length);
      final slice = Uint8List.sublistView(bytes, offset, end);
      // 先挂监听再发块：确认帧可能在 send 之后毫秒级回来，先发后听会丢。
      final ack = _awaitImageFrame(
        'image-upload-chunk-accepted',
        opened.imageId,
      );
      final sent = sendBinary(
        encodeBinaryChunk(
          kBinaryKindImage,
          opened.imageId,
          slice,
          sequence: takeBinarySequence(),
          index: offset ~/ opened.chunkBytes,
          count: (bytes.length / opened.chunkBytes).ceil(),
          total: bytes.length,
          offset: offset,
          eof: end >= bytes.length,
        ),
      );
      if (!sent) {
        await _cancelImageUpload(opened.imageId);
        throw RequestException('FRAME_TOO_LARGE', L10n.tr('bridge-core.s105'));
      }
      final ackData = await ack.timeout(
        Duration(milliseconds: opened.idleTimeoutMs),
        onTimeout: () => throw RequestException(
          'UPLOAD_TIMEOUT',
          L10n.tr('bridge-core.s106', {'idle': opened.idleTimeoutMs}),
        ),
      );
      final next = ackData['nextOffset'];
      if (next is! int || next != end) {
        await _cancelImageUpload(opened.imageId);
        throw RequestException(
          'UPLOAD_OFFSET',
          L10n.tr('bridge-core.s107', {'end': end, 'next': next}),
        );
      }
      offset = next;
      onProgress?.call(offset, bytes.length);
    }
    return ImageUploadCompleted.fromJson(
      await request('image-upload-finish', {'imageId': opened.imageId}),
    );
  }

  /// 二进制下载一张图片（整张读完再返回）。
  ///
  /// 每次 `image-download-read` 拿一块：字节在二进制帧里，元信息在
  /// `image-download-chunk` 文本帧里（offset/bytes/nextOffset/eof）。
  Future<Uint8List> downloadImageBinary({
    required String sessionId,
    required String attachmentId,
  }) async {
    if (!imageBinaryEnabled) {
      throw RequestException('NOT_SUPPORTED', L10n.tr('bridge-core.s108'));
    }
    final opened = ImageDownloadOpened.fromJson(
      await request('image-download-open', {
        'sessionId': sessionId,
        'attachmentId': attachmentId,
      }),
    );
    if (opened.size < 0) {
      throw RequestException('BAD_REPLY', L10n.tr('bridge-core.s109'));
    }
    final out = Uint8List(opened.size);
    var offset = 0;
    while (offset < opened.size) {
      // 两路都要先挂：文本元信息帧与二进制字节帧是**两条**消息，顺序不保证。
      final meta = _awaitImageFrame('image-download-chunk', opened.imageId);
      final chunk = _awaitBinaryChunk(opened.imageId);
      final readOk = await request('image-download-read', {
        'imageId': opened.imageId,
        'offset': offset,
      });
      // 文本元信息帧是这次 read 的权威回执：缺 nextOffset 说明协议错位。
      final metaData = await meta.timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw RequestException(
          'DOWNLOAD_TIMEOUT',
          L10n.tr('bridge-core.s110'),
        ),
      );
      if (readOk['nextOffset'] is int) {
        metaData['nextOffset'] = readOk['nextOffset'];
      }
      final next = metaData['nextOffset'];
      if (next is! int || next <= offset) {
        throw RequestException(
          'DOWNLOAD_OFFSET',
          L10n.tr('bridge-core.s111', {'offset': offset, 'next': next}),
        );
      }
      final bytes = await chunk.timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw RequestException(
          'DOWNLOAD_TIMEOUT',
          L10n.tr('bridge-core.s112'),
        ),
      );
      if (bytes.length != next - offset) {
        throw RequestException(
          'DOWNLOAD_SIZE',
          L10n.tr('bridge-core.s113', {
            'expected': next - offset,
            'actual': bytes.length,
          }),
        );
      }
      out.setRange(offset, next, bytes);
      offset = next;
    }
    return out;
  }

  /// 等一条带 imageId 的文本帧。
  ///
  /// 用广播流 [rawFrames]（而不是 `events`）：这些 kind 没有 requestId 回显，
  /// 也进不了 request 应答队列。
  Future<Map<String, dynamic>> _awaitImageFrame(String kind, String imageId) {
    final completer = Completer<Map<String, dynamic>>();
    late final StreamSubscription<Map<String, dynamic>> sub;
    sub = rawFrames.listen((frame) {
      if (frame['kind'] != kind) return;
      final data = frame['data'];
      if (data is! Map) return;
      final d = Map<String, dynamic>.from(data);
      if (d['imageId'] != imageId) return;
      if (completer.isCompleted) return;
      completer.complete(d);
    });
    // 无论成败都退订：这条流是全连接共享的，泄漏一个监听器就会每次都跑。
    return completer.future.whenComplete(() => sub.cancel());
  }

  /// 等这个 imageId 的二进制块（kind=4 的下载块）。
  Future<Uint8List> _awaitBinaryChunk(String imageId) {
    final completer = Completer<Uint8List>();
    late final StreamSubscription<BinaryChunk> sub;
    sub = binaryChunks.listen((chunk) {
      if (chunk.id != imageId || !chunk.isImage) return;
      if (completer.isCompleted) return;
      completer.complete(chunk.payload);
    });
    return completer.future.whenComplete(() => sub.cancel());
  }

  Future<void> _cancelImageUpload(String imageId) async {
    try {
      await request('image-upload-cancel', {'imageId': imageId});
    } on RequestException {
      // 取消本身失败不覆盖上游错误（那块错误信息更有用）。
    }
  }
}

/// 内联 base64 的帧上限（与桥的 `maxFrameBytes` 同口径，本文件只用于
/// 判断「这张图还能不能内联」）。
const int kInlineImageFrameBudgetBytes = 1024 * 1024;

/// base64 编码后的长度（含 JSON 引号/转义前的估算）。
int inlineBase64Length(int rawBytes) =>
    base64Encode(Uint8List(rawBytes)).length;
