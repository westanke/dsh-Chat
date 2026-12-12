/// 文件分块传输的运行时：分块帧归集器 + 附件上传驱动器。
///
/// 为什么单独一个文件：桥的 `REQUEST_ID_ECHO_EXCLUDED` 表
/// （`src/host/ws-protocol.ts:1052-1069`）排除了 `file-download-chunk` /
/// `file-upload-chunk-accepted` 的 requestId 回显，它们不能走
/// `GatewayClient.request()`，只能按 `transferId` / `uploadId` 归集。归集器、
/// 等待队列与上传驱动器放在这里，避免 `files_frames.dart` 超过 500 行。
///
/// 集成点（gateway.dart 的 `_onFrame`，本层不能改那个文件）：
/// ```dart
/// case 'file-download-chunk':
/// case 'file-upload-chunk-accepted':
///   fileFrameRouterFor(this).ingestFrame(type, data);
/// ```
/// 二进制下载块（`BinaryChunk.isDownload`）由本类自动订阅
/// `GatewayClient.binaryChunks`，文本帧与二进制帧谁先到用谁
/// （桥先回文本、紧随其后发二进制，`src/host/ws-file-transfer.ts:526-543`）。
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../design/l10n.dart';
import 'binary_frames.dart';
import 'dlog.dart';
import 'files_frames.dart';
import 'files_models.dart';
import 'gateway.dart';

/// 分块应答等待上限；桥一次窗口/一块是毫秒级，30s 只兜网络抖动。
const Duration kFileChunkTimeout = Duration(seconds: 30);

/// 上传块连续「nextOffset 不前进/倒退」的容忍次数，超过判协议异常。
const int _kMaxResyncs = 6;

/// 字节的 SHA-256 小写 hex（桥 `sha256` 字段口径，64 位）。
String fileSha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

final Expando<FileFrameRouter> _fileFrameRouters = Expando<FileFrameRouter>(
  'fileFrameRouter',
);

/// 每条连接一个 router（随 GatewayClient 生命周期）。
FileFrameRouter fileFrameRouterFor(GatewayClient gateway) =>
    _fileFrameRouters[gateway] ??= FileFrameRouter._(gateway);

/// 没有 requestId 回显的分块帧归集器。
class FileFrameRouter {
  FileFrameRouter._(this.gateway) {
    _binarySub = gateway.binaryChunks.listen(_onBinary);
    _eventSub = gateway.events.listen(_onEvent);
    _stateSub = gateway.state.listen(_onState);
  }

  final GatewayClient gateway;
  late final StreamSubscription<BinaryChunk> _binarySub;
  late final StreamSubscription<GatewayEvent> _eventSub;
  late final StreamSubscription<GatewayState> _stateSub;
  final Map<String, _Wait<DownloadChunk>> _downloads = {};
  final Map<String, _Wait<UploadChunkAccepted>> _uploads = {};

  /// 是否还有在途分块等待（诊断/测试用）。
  bool get hasPending => _downloads.isNotEmpty || _uploads.isNotEmpty;

  /// 登记下载块等待；**必须在发 `file-download-read` 之前**调用，
  /// 否则同机/局域网下应答可能先于登记到达。
  Future<DownloadChunk> expectDownloadChunk(
    String transferId,
    int offset, {
    Duration timeout = kFileChunkTimeout,
  }) => _expect(
    _downloads,
    transferId,
    offset: offset,
    timeout: timeout,
    onTimeout: () => RequestException(
      'TIMEOUT',
      L10n.tr('bridge-core.s240', {'id': transferId}) +
          L10n.tr('bridge-core.s241'),
      retryable: true,
    ),
  );

  /// 登记一块上传的确认等待（同 uploadId 串行）。
  Future<UploadChunkAccepted> expectUploadAccepted(
    String uploadId, {
    Duration timeout = kFileChunkTimeout,
  }) => _expect(
    _uploads,
    uploadId,
    timeout: timeout,
    onTimeout: () => RequestException(
      'TIMEOUT',
      L10n.tr('bridge-core.s242', {'id': uploadId}) +
          L10n.tr('bridge-core.s243'),
      retryable: true,
    ),
  );

  Future<T> _expect<T>(
    Map<String, _Wait<T>> map,
    String key, {
    int? offset,
    required Duration timeout,
    required RequestException Function() onTimeout,
  }) {
    map
        .remove(key)
        ?.fail(
          RequestException(
            'CANCELLED',
            L10n.tr('bridge-core.s244', {'key': key}),
          ),
        );
    final wait = _Wait<T>(Completer<T>(), offset: offset);
    map[key] = wait;
    wait.timer = Timer(timeout, () {
      if (!identical(map[key], wait)) return;
      map.remove(key);
      wait.fail(onTimeout());
    });
    return wait.completer.future;
  }

  /// 消费一条**文本**分块帧；true = 本层已处理，gateway 不必再分发。
  bool ingestFrame(String kind, Map<String, dynamic> data) {
    switch (kind) {
      case 'file-download-chunk':
        _completeDownload(DownloadChunk.fromJson(data));
        return true;
      case 'file-upload-chunk-accepted':
        final ack = UploadChunkAccepted.fromJson(data);
        _uploads.remove(ack.uploadId)?.complete(ack);
        return true;
      case 'file-download-cancelled':
        final id = data['transferId'];
        if (id is String && id.isNotEmpty) {
          _downloads
              .remove(id)
              ?.fail(
                RequestException(
                  'CANCELLED',
                  L10n.tr('bridge-core.s245', {'id': id}),
                ),
              );
        }
        return true;
      case 'file-upload-cancelled':
        final id = data['uploadId'];
        if (id is String && id.isNotEmpty) {
          _uploads
              .remove(id)
              ?.fail(
                RequestException(
                  'CANCELLED',
                  L10n.tr('bridge-core.s246', {'id': id}),
                ),
              );
        }
        return true;
      default:
        return false;
    }
  }

  /// 发帧失败时丢弃等待（不补错误，调用方会抛自己的 NOT_CONNECTED）。
  void abandonDownload(String transferId) =>
      _downloads.remove(transferId)?.timer?.cancel();

  /// 放弃上传等待（取消/发帧失败）。
  void abandonUpload(String uploadId) =>
      _uploads.remove(uploadId)?.timer?.cancel();

  /// 本连接关闭：结算所有等待，避免 UI 干等。
  void dispose() {
    _failAll(
      _downloads,
      RequestException('NOT_CONNECTED', L10n.tr('bridge-core.s247')),
    );
    _failAll(
      _uploads,
      RequestException('NOT_CONNECTED', L10n.tr('bridge-core.s248')),
    );
    _binarySub.cancel();
    _eventSub.cancel();
    _stateSub.cancel();
  }

  void _onBinary(BinaryChunk chunk) {
    if (chunk.isDownload) _completeDownload(DownloadChunk.fromBinary(chunk));
  }

  void _onEvent(GatewayEvent event) {
    if (event is! GatewayErrorEvent) return;
    // 文本 error 帧只带 requestType，无法指认具体 transfer；按最老一条归因。
    if (event.requestType == 'file-download-read' && _downloads.isNotEmpty) {
      _downloads.remove(_downloads.keys.first)?.fail(event.error);
    } else if (event.requestType == 'file-upload-chunk' &&
        _uploads.isNotEmpty) {
      _uploads.remove(_uploads.keys.first)?.fail(event.error);
    }
  }

  void _onState(GatewayState state) {
    if (state != GatewayState.closed && state != GatewayState.authFailed) {
      return;
    }
    // gateway.dispose()/断线都会走到这里；重连后 router 继续可用。
    _failAll(
      _downloads,
      RequestException('NOT_CONNECTED', L10n.tr('bridge-core.s249')),
    );
    _failAll(
      _uploads,
      RequestException('NOT_CONNECTED', L10n.tr('bridge-core.s250')),
    );
  }

  void _completeDownload(DownloadChunk chunk) {
    final wait = _downloads[chunk.transferId];
    if (wait == null) return; // 迟到的块（已超时/已取消）
    if (chunk.offset != wait.offset) {
      // offset 对不上说明是上一次读的残块（或事件撞车），不能当本次结果。
      DshLog.w(
        'file-download-chunk offset mismatch id=${chunk.transferId} '
        'want=${wait.offset} got=${chunk.offset}',
      );
      return;
    }
    _downloads.remove(chunk.transferId);
    wait.complete(chunk);
  }

  void _failAll<T>(Map<String, _Wait<T>> map, RequestException error) {
    final waits = map.values.toList();
    map.clear();
    for (final wait in waits) {
      wait.fail(error);
    }
  }
}

class _Wait<T> {
  _Wait(this.completer, {this.offset});

  final Completer<T> completer;
  final int? offset;
  Timer? timer;

  void complete(T value) {
    timer?.cancel();
    if (!completer.isCompleted) completer.complete(value);
  }

  void fail(RequestException error) {
    timer?.cancel();
    if (!completer.isCompleted) completer.completeError(error);
  }
}

/// 一次附件分块上传的驱动器：open → chunk（nextOffset 校验/重发）→ finish。
///
/// 典型用法：
/// ```dart
/// final s = WsUploadSession(
///   gateway: gateway,
///   sessionId: sessionId,
///   name: 'a.pdf',
///   bytes: bytes,
/// );
/// final done = await s.run(onProgress: (sent, total) => setState(() {}));
/// ```
///
/// 重发语义（`ws-file-transfer.ts:707-720`）：每块发出后拿 `nextOffset`，
/// 必须等于 `offset + 本块长度`；不等就从 `nextOffset` 继续发剩余部分，
/// 连续多次不前进按协议异常处理。finish 的应答丢了（连接抖动）时，重连后
/// 用 `gateway.uploadStatus(uploadId)` 查 2 分钟内的完成结果，不要重传整个文件。
class WsUploadSession {
  WsUploadSession({
    required this.gateway,
    required this.sessionId,
    required this.name,
    required List<int> bytes,
    this.maxChunkBytes,
  }) : bytes = Uint8List.fromList(bytes);

  final GatewayClient gateway;
  final String sessionId;
  final String name;
  final Uint8List bytes;

  /// 调用方可再压小块上限（例如进度条粒度）；实际取桥 `chunkBytes` 与本值较小者。
  final int? maxChunkBytes;

  UploadOpenResult? _opened;
  UploadCompleted? _completed;
  int _offset = 0;
  bool _running = false;

  /// 已发送/已确认的字节数。
  int get sent => _offset;

  /// 总字节数。
  int get total => bytes.length;

  /// 0..1（空文件直接 1）。
  double get progress => bytes.isEmpty ? 1 : _offset / bytes.length;

  /// 是否已拿到 `uploadId`。
  bool get isOpen => _opened != null;

  UploadCompleted? get completed => _completed;

  String get _sha256 => fileSha256Hex(bytes);

  /// 跑完 open → N×chunk → finish；返回桥的完成回执。
  ///
  /// 失败（网络/协议/桥拒绝）原样抛出 [RequestException]；已 open 的上传
  /// 可再调 [cancel] 清理。失败后重复调用会从当前 `_offset` 继续
  /// （uploadId 与桥偏移仍在）；若桥已清理该传输（例如断线），会得到
  /// `file-upload-not-found`，需换新 session。
  Future<UploadCompleted> run({
    void Function(int sent, int total)? onProgress,
  }) async {
    if (_running) {
      throw StateError(L10n.tr('bridge-core.s251'));
    }
    final done = _completed;
    if (done != null) return done;
    _running = true;
    try {
      final opened = _opened ??= await gateway.openUpload(
        sessionId: sessionId,
        name: name,
        size: total,
        sha256: _sha256,
      );
      final chunkBytes = _pickChunkBytes(opened);
      var resyncs = 0;
      while (_offset < total) {
        final end = _offset + chunkBytes < total ? _offset + chunkBytes : total;
        final slice = Uint8List.sublistView(bytes, _offset, end);
        UploadChunkAccepted ack;
        try {
          ack = await gateway.sendUploadChunk(
            uploadId: opened.uploadId,
            offset: _offset,
            bytes: slice,
            chunkBytes: chunkBytes,
          );
        } on RequestException catch (e) {
          if (e.code != 'file-upload-offset') rethrow;
          // 桥要求的偏移与我们不一致（多半是上一块的确认丢了，桥已收到并推进）。
          // file-upload-offset 不携带期望偏移，只能回查一次 uploadStatus
          // （进行中的传输只有原连接能查，`ws-file-transfer.ts:842-885`）。
          final st = await gateway.uploadStatus(opened.uploadId);
          final resume = st.offset;
          if (st.state != 'uploading' ||
              resume == null ||
              resume == _offset ||
              resume < 0 ||
              resume > total) {
            rethrow;
          }
          DshLog.w(
            'upload offset re-align upload=${opened.uploadId} '
            'from=$_offset to=$resume',
          );
          _offset = resume;
          continue;
        }
        final expected = end;
        if (ack.nextOffset == expected) {
          _offset = expected;
          resyncs = 0;
        } else {
          final next = ack.nextOffset;
          if (next < 0 || next > total) {
            throw RequestException(
              'PROTOCOL',
              L10n.tr('bridge-core.s252', {'next': next, 'total': total}),
            );
          }
          if (next <= _offset) {
            // 桥没有前进（或要求回退）：按 nextOffset 重发，但要有次数上限。
            resyncs++;
            if (resyncs > _kMaxResyncs) {
              throw RequestException(
                'PROTOCOL',
                L10n.tr('bridge-core.s253', {
                  'max': _kMaxResyncs,
                  'next': next,
                  'offset': _offset,
                }),
              );
            }
          }
          DshLog.w(
            'upload resync upload=${opened.uploadId} from=$_offset to=$next '
            'expected=$expected',
          );
          _offset = next;
          continue;
        }
        onProgress?.call(_offset, total);
      }
      final completed = await gateway.finishUpload(opened.uploadId);
      _completed = completed;
      return completed;
    } finally {
      _running = false;
    }
  }

  /// 取消本次上传（幂等；已完成时桥回 cancelled 也算成功）。
  Future<void> cancel() async {
    final opened = _opened;
    if (opened == null) return;
    await gateway.cancelUpload(opened.uploadId);
  }

  /// 实际块大小：桥声明值 → 调用方上限 → 本连接单帧能安全 base64 的上限。
  int _pickChunkBytes(UploadOpenResult opened) {
    var size = opened.chunkBytes > 0 ? opened.chunkBytes : 256 * 1024;
    final cap = maxChunkBytes;
    if (cap != null && cap > 0 && cap < size) size = cap;
    // base64 后膨胀 4/3，再留组帧余量；1 MiB 上限下约 785 KiB，
    // 不会压到桥默认的 256 KiB，只给自定义小上限兜底。
    final frameMax = ((gateway.frameLimitBytes - 2048) ~/ 4) * 3;
    if (frameMax > 0 && size > frameMax) size = frameMax;
    if (size <= 0) size = 1;
    return size;
  }
}
