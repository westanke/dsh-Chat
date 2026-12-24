/// 文件操作面板的非 UI 动作层：路径归一、错误文案、下载/上传驱动器。
///
/// 根内写/改名/删除只收相对路径，产物卡是绝对路径，动作前先经 REST
/// `roots/resolve` 归一；下载/上传属于会话沙箱，sessionId 由面板兜底。
library;

import 'dart:typed_data';

import '../bridge/files_frames.dart' as ff;
import '../bridge/files_models.dart';
import '../bridge/files_transfer.dart';
import '../bridge/gateway.dart';
import '../design/l10n.dart';

/// 用户主动取消（不是失败，面板不该弹「操作失败」）。
class FileOpCancelled implements Exception {
  const FileOpCancelled();
}

/// 文件动作失败 → 用户可读中文；其余错误统一给通用失败 + 可重试。
String fileOpErrorMessage(Object error) {
  if (error is FileOpCancelled) return L10n.tr('ui-misc.s100');
  if (error is! RequestException) return L10n.tr('ui-misc.s103');
  switch (error.code) {
    case 'FILE_404':
      return L10n.tr('ui-misc.s104');
    case 'FILE_NOT_FOUND':
      return L10n.tr('bridge-net.s207');
    case 'FILE_OUTSIDE_ROOTS':
      return L10n.tr('bridge-net.s208');
    case 'FORBIDDEN_SCOPE':
      return L10n.tr('ui-misc.s105');
    case 'PROTOCOL':
      return L10n.tr('ui-misc.s106');
    case 'CANCELLED':
      return L10n.tr('ui-misc.s100');
    case 'PAYLOAD_TOO_LARGE':
      return L10n.tr('ui-misc.s107');
    case 'SHA256_MISMATCH':
      return L10n.tr('ui-misc.s108');
    case 'NOT_SUPPORTED':
      return L10n.tr('ui-misc.s109');
    case 'TIMEOUT':
    case 'NOT_CONNECTED':
      return L10n.tr('ui-misc.s110');
    default:
      return L10n.tr('ui-misc.s103');
  }
}

/// 取消类错误（用户点取消或桥回 `file-download-cancelled`）。
bool fileOpWasCancelled(Object error) =>
    error is FileOpCancelled ||
    (error is RequestException && error.code == 'CANCELLED');

/// 字节数的短文案（进度/回收站行用）。
String formatFileBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = unit == 0 ? '$bytes' : value.toStringAsFixed(unit == 1 ? 0 : 1);
  return '$text ${units[unit]}';
}

/// 文件名是否可安全作为根内路径的一段。
bool isValidFileName(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty || trimmed == '.' || trimmed == '..') return false;
  if (trimmed.contains('/') || trimmed.contains('\\')) return false;
  return trimmed.length <= 255;
}

/// 同目录下的新根内路径（保留目录部分）。
String siblingWirePath(String path, String newName) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? newName : '${path.substring(0, slash + 1)}$newName';
}

/// 动作的路径上下文：根 id + 根内相对路径。
class FileOpsTarget {
  const FileOpsTarget({required this.rootId, required this.path});

  final String rootId;
  final String path;
}

/// 绝对路径 → 已登记根内相对路径；已经是相对路径就原样返回。
Future<FileOpsTarget> resolveFileOpsTarget(
  GatewayClient gateway,
  String path,
) async {
  if (!path.startsWith('/')) return FileOpsTarget(rootId: '', path: path);
  final resolved = await gatewayResolvePath(gateway, path);
  return FileOpsTarget(rootId: resolved.rootId, path: resolved.path);
}

String? _preferredRoot(String? explicit, String resolved) => resolved.isNotEmpty
    ? resolved
    : (explicit != null && explicit.isNotEmpty ? explicit : null);

/// 重命名（`file-rename`，需 `file-write-v1`）。
Future<FileRenameResult> renameWorkspaceFile({
  required GatewayClient gateway,
  required String path,
  required String newName,
  String? rootId,
}) async {
  if (!isValidFileName(newName)) {
    throw RequestException('BAD_NAME', L10n.tr('ui-misc.s111'));
  }
  final target = await resolveFileOpsTarget(gateway, path);
  return ff.FileFrames(gateway).renameFile(
    rootId: _preferredRoot(rootId, target.rootId),
    from: target.path,
    to: siblingWirePath(target.path, newName.trim()),
  );
}

/// 删除（移入回收站，`file-delete`）。
Future<FileDeleteResult> deleteWorkspaceFile({
  required GatewayClient gateway,
  required String path,
  String? rootId,
}) async {
  final target = await resolveFileOpsTarget(gateway, path);
  return ff.FileFrames(gateway).deleteFile(
    rootId: _preferredRoot(rootId, target.rootId),
    path: target.path,
  );
}

/// 列回收站（`trash-list`，需 `file-trash-v1`）。
Future<TrashList> listWorkspaceTrash(GatewayClient gateway, {int? limit}) =>
    ff.FileFrames(gateway).listTrash(limit: limit);

/// 从回收站恢复（`trash-restore`）。
Future<TrashRestoreResult> restoreWorkspaceTrash({
  required GatewayClient gateway,
  required String trashId,
  bool overwrite = false,
}) => ff.FileFrames(gateway).restoreTrash(trashId, overwrite: overwrite);

/// 下载进度：按 offset 严格聚合，乱序块直接判 `PROTOCOL`。
class FileDownloadProgress {
  FileDownloadProgress({required this.total}) : assert(total >= 0);

  final int total;
  final BytesBuilder _data = BytesBuilder(copy: false);
  int _offset = 0;

  /// 文本 eof 帧携带的整文件 SHA-256（二进制路径为 null）。
  String? lastSha256;

  int get offset => _offset;
  double get fraction => total <= 0 ? 1 : (_offset / total).clamp(0.0, 1.0);

  void add(DownloadChunk chunk) {
    if (chunk.offset != _offset) {
      throw RequestException(
        'PROTOCOL',
        L10n.tr('ui-misc.s112', {'expected': _offset, 'actual': chunk.offset}),
      );
    }
    if (chunk.eof && chunk.sha256 != null && chunk.sha256!.isNotEmpty) {
      lastSha256 = chunk.sha256;
    }
    _data.add(chunk.data);
    _offset += chunk.length;
  }

  Uint8List takeBytes() => _data.takeBytes();
}

/// 下载完成后的结果（面板拿它去系统查看器/分享）。
class FileDownloadResult {
  const FileDownloadResult({
    required this.name,
    required this.mimeType,
    required this.bytes,
  });

  final String name;
  final String mimeType;
  final Uint8List bytes;
}

/// 一次分块下载：open → 按 offset 循环 read → 校验 eof sha256。
class FileDownloadSession {
  FileDownloadSession({
    required this.gateway,
    required this.sessionId,
    required this.path,
  });

  final GatewayClient gateway;
  final String sessionId;

  /// 会话沙箱内的相对路径（面板先经 [resolveFileOpsTarget] 归一）。
  final String path;

  DownloadOpenResult? _opened;
  FileDownloadProgress? _progress;
  FileDownloadResult? _result;
  bool _cancelRequested = false;
  bool _running = false;

  int get offset => _progress?.offset ?? 0;
  bool get isCancelled => _cancelRequested && _result == null;

  Future<FileDownloadResult> run({
    void Function(FileDownloadProgress progress)? onProgress,
  }) async {
    if (_running) throw StateError(L10n.tr('ui-misc.s113'));
    final done = _result;
    if (done != null) return done;
    if (_cancelRequested) throw const FileOpCancelled();
    _running = true;
    try {
      final opened = _opened ??= await ff.FileFrames(gateway)
          .openDownload(sessionId: sessionId, path: path);
      if (_cancelRequested) {
        await _cancelQuietly(opened.transferId);
        throw const FileOpCancelled();
      }
      final progress = _progress ??= FileDownloadProgress(total: opened.size);
      while (true) {
        if (_cancelRequested) {
          await _cancelQuietly(opened.transferId);
          throw const FileOpCancelled();
        }
        final chunk = await ff.FileFrames(gateway)
            .readDownload(opened.transferId, offset: progress.offset);
        progress.add(chunk);
        onProgress?.call(progress);
        if (chunk.eof) break;
      }
      if (progress.offset != opened.size) {
        throw RequestException(
          'PROTOCOL',
          L10n.tr('ui-misc.s114', {
            'received': progress.offset,
            'declared': opened.size,
          }),
        );
      }
      final bytes = progress.takeBytes();
      final serverSha = progress.lastSha256;
      final actualSha = (serverSha != null || opened.size > 0)
          ? fileSha256Hex(bytes)
          : null;
      if (serverSha != null && serverSha.isNotEmpty && actualSha != serverSha) {
        throw RequestException('SHA256_MISMATCH', L10n.tr('ui-misc.s115'));
      }
      final result = FileDownloadResult(
        name: opened.name.isEmpty ? _baseName(opened.path) : opened.name,
        mimeType: opened.mediaType,
        bytes: bytes,
      );
      _result = result;
      return result;
    } finally {
      _running = false;
    }
  }

  Future<void> cancel() async {
    _cancelRequested = true;
    final id = _opened?.transferId;
    if (id != null) await _cancelQuietly(id);
  }

  Future<void> _cancelQuietly(String transferId) async {
    try {
      await ff.FileFrames(gateway).cancelDownload(transferId);
    } on Exception {
      // 幂等：连接已断时取消帧发不出去，本地状态仍然是已取消。
    }
  }
}

/// 上传分块计划中的一片。
class UploadSlice {
  const UploadSlice({
    required this.index,
    required this.offset,
    required this.length,
  });

  final int index;
  final int offset;
  final int length;

  int get end => offset + length;
}

/// 把 [total] 字节按 [chunkBytes] 切成 `(index, offset, length)`；确认里的
/// `nextOffset` 可能要求从任意偏移重发，所以实际发块仍以当前 `_sent` 为准。
List<UploadSlice> planUploadChunks(int total, int chunkBytes) {
  if (total < 0) {
    throw ArgumentError.value(total, 'total', L10n.tr('ui-misc.s116'));
  }
  if (chunkBytes <= 0) {
    throw ArgumentError.value(
      chunkBytes,
      'chunkBytes',
      L10n.tr('ui-misc.s117'),
    );
  }
  final slices = <UploadSlice>[];
  for (var offset = 0; offset < total; offset += chunkBytes) {
    final end = offset + chunkBytes < total ? offset + chunkBytes : total;
    slices.add(
      UploadSlice(index: slices.length, offset: offset, length: end - offset),
    );
  }
  return slices;
}

/// 上传进度快照（面板显示「第 N/M 块」）。
class FileUploadProgress {
  const FileUploadProgress({
    required this.sent,
    required this.total,
    required this.chunkIndex,
    required this.chunkCount,
  });

  final int sent;
  final int total;

  /// 1 起；重发时按当前偏移重算。
  final int chunkIndex;
  final int chunkCount;

  double get fraction => total <= 0 ? 1 : (sent / total).clamp(0.0, 1.0);
}

const int _kMaxUploadResyncs = 6;

/// 一次附件分块上传：open → chunk（校验 nextOffset）→ finish；暴露取消与
/// 分块序号，取消后下一块前停下并清理桥侧传输。
class FileUploadTask {
  FileUploadTask({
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
  final int? maxChunkBytes;
  UploadOpenResult? _opened;
  UploadCompleted? _completed;
  int _sent = 0;
  int _chunkIndex = 0;
  int _chunkCount = 0;
  bool _cancelRequested = false;
  bool _running = false;
  int get sent => _sent;
  int get total => bytes.length;
  int get chunkIndex => _chunkIndex;
  int get chunkCount => _chunkCount;
  bool get isCancelled => _cancelRequested && _completed == null;
  UploadCompleted? get completed => _completed;
  Future<UploadCompleted> run({
    void Function(FileUploadProgress progress)? onProgress,
  }) async {
    if (_running) throw StateError(L10n.tr('ui-misc.s118'));
    final done = _completed;
    if (done != null) return done;
    if (_cancelRequested) throw const FileOpCancelled();
    _running = true;
    try {
      final opened = _opened ??= await ff.FileFrames(gateway).openUpload(
        sessionId: sessionId,
        name: name,
        size: total,
        sha256: fileSha256Hex(bytes),
      );
      if (opened.maxBytes > 0 && total > opened.maxBytes) {
        await _cancelQuietly(opened.uploadId);
        throw RequestException(
          'PAYLOAD_TOO_LARGE',
          L10n.tr('ui-misc.s119', {'max': opened.maxBytes}),
        );
      }
      if (_cancelRequested) {
        await _cancelQuietly(opened.uploadId);
        throw const FileOpCancelled();
      }
      if (total == 0) {
        final completed = await ff.FileFrames(gateway)
            .finishUpload(opened.uploadId);
        _completed = completed;
        return completed;
      }
      final chunkBytes = _pickChunkBytes(opened);
      _chunkCount = planUploadChunks(total, chunkBytes).length;
      var resyncs = 0;
      while (_sent < total) {
        if (_cancelRequested) {
          await _cancelQuietly(opened.uploadId);
          throw const FileOpCancelled();
        }
        final offset = _sent;
        final length = total - offset < chunkBytes
            ? total - offset
            : chunkBytes;
        _chunkIndex = offset ~/ chunkBytes + 1;
        final slice = Uint8List.sublistView(bytes, offset, offset + length);
        UploadChunkAccepted ack;
        try {
          ack = await ff.FileFrames(gateway).sendUploadChunk(
            uploadId: opened.uploadId,
            offset: offset,
            bytes: slice,
            chunkBytes: chunkBytes,
          );
        } on RequestException catch (error) {
          if (_cancelRequested) throw const FileOpCancelled();
          if (error.code != 'file-upload-offset') rethrow;
          final status = await ff.FileFrames(gateway)
              .uploadStatus(opened.uploadId);
          final resume = status.offset;
          if (!status.isUploading ||
              resume == null ||
              resume == _sent ||
              resume < 0 ||
              resume > total) {
            rethrow;
          }
          _sent = resume;
          continue;
        }
        if (_cancelRequested) {
          await _cancelQuietly(opened.uploadId);
          throw const FileOpCancelled();
        }
        final expected = offset + length;
        if (ack.nextOffset == expected) {
          _sent = expected;
          resyncs = 0;
        } else {
          final next = ack.nextOffset;
          if (next < 0 || next > total) {
            throw RequestException(
              'PROTOCOL',
              L10n.tr('ui-misc.s120', {'next': next, 'total': total}),
            );
          }
          if (next <= _sent) {
            resyncs++;
            if (resyncs > _kMaxUploadResyncs) {
              throw RequestException(
                'PROTOCOL',
                L10n.tr('ui-misc.s121', {
                  'max': _kMaxUploadResyncs,
                  'next': next,
                  'sent': _sent,
                }),
              );
            }
          }
          _sent = next;
          continue;
        }
        onProgress?.call(
          FileUploadProgress(
            sent: _sent,
            total: total,
            chunkIndex: _chunkIndex,
            chunkCount: _chunkCount,
          ),
        );
      }
      final completed = await ff.FileFrames(gateway)
          .finishUpload(opened.uploadId);
      _completed = completed;
      return completed;
    } finally {
      _running = false;
    }
  }

  Future<void> cancel() async {
    _cancelRequested = true;
    final id = _opened?.uploadId;
    if (id != null) await _cancelQuietly(id);
  }

  Future<void> _cancelQuietly(String uploadId) async {
    try {
      await ff.FileFrames(gateway).cancelUpload(uploadId);
    } on Exception {
      // 幂等：连接已断时取消帧发不出去，本地状态仍然是已取消。
    }
  }

  int _pickChunkBytes(UploadOpenResult opened) {
    var size = opened.chunkBytes > 0 ? opened.chunkBytes : 256 * 1024;
    final cap = maxChunkBytes;
    if (cap != null && cap > 0 && cap < size) size = cap;
    final frameMax = ((gateway.frameLimitBytes - 2048) ~/ 4) * 3;
    if (frameMax > 0 && size > frameMax) size = frameMax;
    return size < 1 ? 1 : size;
  }
}

String _baseName(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? path : path.substring(slash + 1);
}
