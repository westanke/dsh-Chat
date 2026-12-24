/// 文件 / 回收站 / 传输 / 附件帧的客户端封装（`/ws/mobile` 协议层，无 UI）。
///
/// 覆盖的帧（协议事实来源 dsh-remote-bridge，2026-12-03 HEAD）：
/// - 根内写/改名/删除：`file-write` / `file-rename` / `file-delete`
///   （`ws-files.ts:72-338`，能力位 `file-write-v1`）。
/// - 回收站：`trash-list` / `trash-restore`
///   （`ws-files.ts:340-414`，能力位 `file-trash-v1`）。
/// - 会话内解析/下载：`file-resolve` / `file-download-open` / `-read` / `-cancel`
///   （`ws-file-transfer.ts:324-590`，归在 `file-browse-v1` 能力位下）。
/// - 附件分块上传：`file-upload-open` / `-chunk` / `-finish` / `-cancel` /
///   `-status`（`ws-file-transfer.ts:238-907`，能力位
///   `attachment-chunked-upload-v1`）。
/// - 单帧附件：`attachment`（`ws-basic.ts:136-152`）。
///
/// 两条不能混的传输语义：
/// 1. 下载是 **offset 窗口读**：`chunkBytes` 只是单次窗口，整文件按 offset
///    反复读，offset 必须等于下一个未读字节（否则 `file-transfer-offset`）。
/// 2. 上传是 **累计写**：每块从桥确认的 `nextOffset` 继续，不匹配就重发。
///
/// 单帧上限：桥默认 1 MiB（`ws-protocol.ts:100`，实际值看
/// `GatewayClient.frameLimitBytes`）。`file-write` / `attachment` 的 base64
/// 载荷**绝不能超过一帧**：根内写没有分块帧（只有 REST PUT，本客户端未接），
/// 大文件只能走 `file-upload-open` 分块（写的是会话附件）。二进制帧是唯一
/// 不 base64 的通道：下载块支持；上传块因 GatewayClient 没有公开的二进制
/// 发送 API，暂只发文本块。
///
/// `file-download-chunk` / `file-upload-chunk-accepted` 在桥的
/// `REQUEST_ID_ECHO_EXCLUDED` 表里（`ws-protocol.ts:1052-1069`），不能走
/// `request()`；归集与等待在 `files_transfer.dart` 的 [FileFrameRouter]，文本块
/// 需 gateway.dart 在对应的两个 case 调 `fileFrameRouterFor(this).ingestFrame`。
/// 二进制下载块由 router 自动订阅 `GatewayClient.binaryChunks`；
/// `readDownload(binary:true)` 时文本/二进制块谁先到用谁
/// （桥先回文本、紧随其后发二进制，`ws-file-transfer.ts:526-543`）。
library;

import 'dart:convert';

import '../design/l10n.dart';
import 'capabilities.dart';
import 'files_models.dart';
import 'files_transfer.dart';
import 'gateway.dart';

/// 组帧外壳（type/requestId/字段名/转义）的保守预留字节数。
const int _kFrameOverheadBytes = 1024;

/// `GatewayClient` 上的文件帧封装；每个应答都是强类型模型。
extension FileFrames on GatewayClient {
  /// 分块帧归集器（下载/上传块应答都走它，见 `files_transfer.dart`）。
  FileFrameRouter get fileFrames => fileFrameRouterFor(this);

  /// 写已登记根内相对路径（`ws-files.ts:72-300`）。
  ///
  /// [expectedSha256]：命中已有内容时幂等返回，内容不同则 412
  /// `SHA256_MISMATCH`；[createParents] 逐级创建父目录，已存在不报错
  /// （`ws-files.ts:484-496`）。载荷 base64 进单帧，**超过本连接单帧上限会
  /// 本地直接报 `PAYLOAD_TOO_LARGE`**（协议没有分块根写帧，大文件走会话附件）。
  Future<FileWriteResult> writeFile({
    String? rootId,
    required String path,
    required List<int> bytes,
    String? expectedSha256,
    bool createParents = false,
  }) async {
    _requireCapability(DsCapabilities.fileWrite, L10n.tr('bridge-core.s78'));
    _requireFrame('file-write', L10n.tr('bridge-core.s78'));
    final encoded = base64.encode(bytes);
    _checkBase64Frame(encoded.length, 'file-write', L10n.tr('bridge-core.s79'));
    final r = await request('file-write', {
      'rootId': ?rootId,
      'path': path,
      'content': encoded,
      'expectedSha256': ?expectedSha256,
      if (createParents) 'createParents': true,
    });
    return FileWriteResult.fromJson(r);
  }

  /// 改名（`ws-files.ts:305-321`）；[from] / [to] 都是根内相对路径。
  Future<FileRenameResult> renameFile({
    String? rootId,
    required String from,
    required String to,
  }) async {
    _requireCapability(DsCapabilities.fileWrite, L10n.tr('bridge-core.s80'));
    _requireFrame('file-rename', L10n.tr('bridge-core.s80'));
    final r = await request('file-rename', {
      'rootId': ?rootId,
      'from': from,
      'to': to,
    });
    return FileRenameResult.fromJson(r);
  }

  /// 删除（移入回收站，`ws-files.ts:326-338`）；返回的 `trashId` 可恢复。
  Future<FileDeleteResult> deleteFile({
    String? rootId,
    required String path,
  }) async {
    _requireCapability(DsCapabilities.fileWrite, L10n.tr('bridge-core.s81'));
    _requireFrame('file-delete', L10n.tr('bridge-core.s81'));
    final r = await request('file-delete', {'rootId': ?rootId, 'path': path});
    return FileDeleteResult.fromJson(r);
  }

  /// 列回收站（`ws-files.ts:340-366`）；[limit] 缺省 200，桥上限 500。
  Future<TrashList> listTrash({int? limit}) async {
    _requireCapability(DsCapabilities.fileTrash, L10n.tr('bridge-core.s82'));
    _requireFrame('trash-list', L10n.tr('bridge-core.s82'));
    return TrashList.fromJson(await request('trash-list', {'limit': ?limit}));
  }

  /// 恢复（`ws-files.ts:368-410`）；[overwrite] false 且目标已存在 → 409。
  Future<TrashRestoreResult> restoreTrash(
    String trashId, {
    bool overwrite = false,
  }) async {
    _requireCapability(DsCapabilities.fileTrash, L10n.tr('bridge-core.s83'));
    _requireFrame('trash-restore', L10n.tr('bridge-core.s83'));
    return TrashRestoreResult.fromJson(
      await request('trash-restore', {
        'trashId': trashId,
        if (overwrite) 'overwrite': true,
      }),
    );
  }

  /// 会话内路径 → 文件元信息（`ws-file-transfer.ts:324-343`）。
  Future<FileResolveResult> resolveFile({
    required String sessionId,
    required String path,
  }) async {
    _requireCapability(DsCapabilities.fileBrowse, L10n.tr('bridge-core.s84'));
    _requireFrame('file-resolve', L10n.tr('bridge-core.s84'));
    return FileResolveResult.fromJson(
      await request('file-resolve', {'sessionId': sessionId, 'path': path}),
    );
  }

  /// 打开下载传输（`ws-file-transfer.ts:458-490`）；整文件按 offset 反复读。
  Future<DownloadOpenResult> openDownload({
    required String sessionId,
    required String path,
  }) async {
    _requireCapability(DsCapabilities.fileBrowse, L10n.tr('bridge-core.s85'));
    _requireFrame('file-download-open', L10n.tr('bridge-core.s85'));
    return DownloadOpenResult.fromJson(
      await request('file-download-open', {
        'sessionId': sessionId,
        'path': path,
      }),
    );
  }

  /// 读一块下载数据（`ws-file-transfer.ts:492-560`）。
  ///
  /// [offset] 必须等于下一个未读字节（第一次是 0），否则桥回
  /// `file-transfer-offset`。
  ///
  /// [binary] 为 null 时按能力位 `binary-framing-v1` 自动决定：有能力位就带
  /// `binary:true`，桥会额外发一个 `BinaryChunk`（kind=download，应答无
  /// `sha256`）；没有能力位则只能走文本块（需要 gateway.dart 转发分块帧）。
  ///
  /// 超时（[kFileChunkTimeout]）说明桥可能已推进 offset：**不要用旧 offset
  /// 重读**，应 [cancelDownload] 后重新 [openDownload]。
  Future<DownloadChunk> readDownload(
    String transferId, {
    required int offset,
    bool? binary,
  }) async {
    _requireCapability(DsCapabilities.fileBrowse, L10n.tr('bridge-core.s85'));
    _requireFrame('file-download-read', L10n.tr('bridge-core.s85'));
    if (offset < 0) {
      throw ArgumentError.value(offset, 'offset', L10n.tr('bridge-core.s86'));
    }
    final useBinary = binary ?? hasCapability(DsCapabilities.binaryFraming);
    final chunk = fileFrames.expectDownloadChunk(transferId, offset);
    bool sent;
    try {
      sent = sendRawFrame({
        'type': 'file-download-read',
        'transferId': transferId,
        'offset': offset,
        if (useBinary) 'binary': true,
      });
    } catch (_) {
      fileFrames.abandonDownload(transferId);
      rethrow;
    }
    if (!sent) {
      fileFrames.abandonDownload(transferId);
      throw RequestException('NOT_CONNECTED', L10n.tr('bridge-core.s87'));
    }
    return chunk;
  }

  /// 取消下载（`ws-file-transfer.ts:560-590`）；幂等，作废同 transfer 的等待。
  Future<void> cancelDownload(String transferId) async {
    _requireCapability(DsCapabilities.fileBrowse, L10n.tr('bridge-core.s88'));
    _requireFrame('file-download-cancel', L10n.tr('bridge-core.s88'));
    fileFrames.abandonDownload(transferId);
    await request('file-download-cancel', {'transferId': transferId});
  }

  /// 打开附件分块上传（`ws-file-transfer.ts:600-680`）。
  ///
  /// [size] 是声明总字节数，[sha256] 是整文件 SHA-256 小写 hex（64 位）。
  /// 桥按设备保留**已结束**结果 2 分钟（`ws-file-transfer.ts:120-126`），
  /// 重连后可用 [uploadStatus] 查 finish 是否已成功；**进行中**的上传随旧连接
  /// 一起清理（`:892-900`），不能跨连接续传偏移。
  Future<UploadOpenResult> openUpload({
    required String sessionId,
    required String name,
    required int size,
    required String sha256,
  }) async {
    _requireCapability(
      DsCapabilities.attachmentChunkedUpload,
      L10n.tr('bridge-core.s89'),
    );
    _requireFrame('file-upload-open', L10n.tr('bridge-core.s89'));
    if (size < 0) {
      throw ArgumentError.value(size, 'size', L10n.tr('bridge-core.s90'));
    }
    return UploadOpenResult.fromJson(
      await request('file-upload-open', {
        'sessionId': sessionId,
        'name': name,
        'size': size,
        'sha256': sha256,
      }),
    );
  }

  /// 发一块上传数据（`ws-file-transfer.ts:682-726`），等确认后返回。
  ///
  /// **必须校验 `nextOffset == offset + bytes.length`**（[WsUploadSession] 已做）；
  /// 不等时从 `nextOffset` 重发，不要直接放弃。
  ///
  /// 该确认在桥的 requestId 排除表里，所以本方法不走 `request()`，而是先登记
  /// [FileFrameRouter.expectUploadAccepted] 再发原始帧。文本块 base64 后约
  /// 4/3 体积（默认 256 KiB 块 ≈ 341 KiB 帧），安全；超单帧本地拒绝。二进制
  /// 上传块目前 GatewayClient 没有公开的发送 API，本层只发文本块。
  Future<UploadChunkAccepted> sendUploadChunk({
    required String uploadId,
    required int offset,
    required List<int> bytes,
    int? chunkBytes,
  }) async {
    _requireCapability(
      DsCapabilities.attachmentChunkedUpload,
      L10n.tr('bridge-core.s89'),
    );
    _requireFrame('file-upload-chunk', L10n.tr('bridge-core.s89'));
    if (bytes.isEmpty) {
      throw ArgumentError(L10n.tr('bridge-core.s91'));
    }
    if (offset < 0) {
      throw ArgumentError.value(offset, 'offset', L10n.tr('bridge-core.s92'));
    }
    if (chunkBytes != null && bytes.length > chunkBytes) {
      throw RequestException(
        'PAYLOAD_TOO_LARGE',
        L10n.tr('bridge-core.s93', {
          'bytes': bytes.length,
          'chunk': chunkBytes,
        }),
      );
    }
    final encoded = base64.encode(bytes);
    _checkBase64Frame(
      encoded.length,
      'file-upload-chunk',
      L10n.tr('bridge-core.s94'),
    );
    final ack = fileFrames.expectUploadAccepted(uploadId);
    bool sent;
    try {
      sent = sendRawFrame({
        'type': 'file-upload-chunk',
        'uploadId': uploadId,
        'offset': offset,
        'data': encoded,
      });
    } catch (_) {
      fileFrames.abandonUpload(uploadId);
      rethrow;
    }
    if (!sent) {
      fileFrames.abandonUpload(uploadId);
      throw RequestException('NOT_CONNECTED', L10n.tr('bridge-core.s95'));
    }
    return ack;
  }

  /// 完成上传（`ws-file-transfer.ts:728-815`），返回附件回执。
  Future<UploadCompleted> finishUpload(String uploadId) async {
    _requireCapability(
      DsCapabilities.attachmentChunkedUpload,
      L10n.tr('bridge-core.s89'),
    );
    _requireFrame('file-upload-finish', L10n.tr('bridge-core.s89'));
    return UploadCompleted.fromJson(
      await request('file-upload-finish', {'uploadId': uploadId}),
    );
  }

  /// 取消上传（`ws-file-transfer.ts:817-840`）；幂等。
  Future<void> cancelUpload(String uploadId) async {
    _requireCapability(
      DsCapabilities.attachmentChunkedUpload,
      L10n.tr('bridge-core.s96'),
    );
    _requireFrame('file-upload-cancel', L10n.tr('bridge-core.s96'));
    fileFrames.abandonUpload(uploadId);
    await request('file-upload-cancel', {'uploadId': uploadId});
  }

  /// 查上传状态（`ws-file-transfer.ts:842-885`）。
  ///
  /// 已结束结果保留 2 分钟且按设备归属（重连可查）；未知/过期 →
  /// `file-upload-not-found`。`state:'uploading'` 只可能出现在原连接上。
  Future<UploadStatus> uploadStatus(String uploadId) async {
    _requireCapability(
      DsCapabilities.attachmentChunkedUpload,
      L10n.tr('bridge-core.s97'),
    );
    _requireFrame('file-upload-status', L10n.tr('bridge-core.s97'));
    return UploadStatus.fromJson(
      await request('file-upload-status', {'uploadId': uploadId}),
    );
  }

  /// 单帧附件上传（`ws-basic.ts:136-152`）：适合小图/小文件。
  ///
  /// 大文件不要用这条 —— 载荷 base64 进一帧，超过 `frameLimitBytes` 本地
  /// 拒绝，请走 [openUpload] 分块。
  ///
  /// 能力位说明：`attachment` 帧早于 `attachment-chunked-upload-v1` 能力位
  /// 存在（该位的依据是 REST 分块端点，`capabilities.ts:123`），因此这里只判
  /// 帧面，不拿分块能力位误伤老桥的小附件路径。
  Future<AttachmentReceipt> sendAttachment({
    required String sessionId,
    required List<int> bytes,
    String? name,
  }) async {
    _requireFrame('attachment', L10n.tr('bridge-core.s98'));
    final encoded = base64.encode(bytes);
    _checkBase64Frame(encoded.length, 'attachment', L10n.tr('bridge-core.s99'));
    final r = await request('attachment', {
      'sessionId': sessionId,
      'data': encoded,
      if (name != null && name.isNotEmpty) 'name': name,
    });
    return AttachmentReceipt.fromJson(r);
  }

  // -------------------------------------------------------------------------
  // 能力位 / 帧面 / 体积预检
  // -------------------------------------------------------------------------

  void _requireCapability(String bit, String feature) {
    if (!hasCapability(bit)) {
      throw RequestException(
        'NOT_SUPPORTED',
        L10n.tr('bridge-core.s100', {'feature': feature}),
      );
    }
  }

  /// hello 的 `frames` 表为空 = 老桥没声明帧面，不能据此判死；非空才校验。
  void _requireFrame(String type, String feature) {
    if (supportedFrames.isNotEmpty && !hasFrame(type)) {
      throw RequestException(
        'NOT_SUPPORTED',
        L10n.tr('bridge-core.s100', {'feature': feature}),
      );
    }
  }

  /// base64 载荷 + JSON 外壳的保守预检；超限宁可在本地抛，也不发出去换
  /// close 1009。
  void _checkBase64Frame(int base64Chars, String feature, String hint) {
    final projected = base64Chars + _kFrameOverheadBytes;
    if (projected > frameLimitBytes) {
      throw RequestException(
        'PAYLOAD_TOO_LARGE',
        L10n.tr('bridge-core.s101', {
          'feature': feature,
          'projected': projected,
          'limit': frameLimitText(frameLimitBytes),
          'hint': hint,
        }),
      );
    }
  }
}
