import 'dart:convert';
import 'dart:typed_data';

import 'package:dshchat/bridge/capabilities.dart';
import 'package:dshchat/bridge/files_models.dart';
import 'package:dshchat/bridge/files_transfer.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/ui/file_ops_actions.dart';
import 'package:flutter_test/flutter_test.dart';

/// 假 gateway：下载/上传的 `request` 与原始帧都在进程内应答。
class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1') {
    capabilities = const [
      DsCapabilities.fileBrowse,
      DsCapabilities.attachmentChunkedUpload,
    ];
  }

  final Uint8List _download = Uint8List.fromList(utf8.encode('abcdef'));
  final List<int> _uploaded = [];
  int _uploadSize = 0;

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    switch (type) {
      case 'file-download-open':
        return <String, dynamic>{
          'sessionId': 's',
          'transferId': 't1',
          'path': 'a.txt',
          'name': 'a.txt',
          'mediaType': 'text/plain',
          'size': _download.length,
          'chunkBytes': 3,
        };
      case 'file-upload-open':
        _uploadSize = payload['size'] as int;
        return <String, dynamic>{
          'uploadId': 'u1',
          'sessionId': 's',
          'name': payload['name'],
          'size': _uploadSize,
          'chunkBytes': 4,
          'maxBytes': 0,
          'idleTimeoutMs': 0,
        };
      case 'file-upload-finish':
        return <String, dynamic>{
          'uploadId': 'u1',
          'sessionId': 's',
          'receiptId': 'r1',
          'file': <String, dynamic>{
            'attachmentId': 'a1',
            'name': 'up.bin',
            'bytes': _uploaded.length,
          },
          'sha256': fileSha256Hex(_uploaded),
        };
      case 'file-download-cancel':
      case 'file-upload-cancel':
        return <String, dynamic>{};
      default:
        return <String, dynamic>{'sessionId': 's'};
    }
  }

  @override
  bool sendRawFrame(Map<String, dynamic> frame) {
    final type = frame['type'];
    final router = fileFrameRouterFor(this);
    if (type == 'file-download-read') {
      final offset = frame['offset'] as int;
      final end = offset + 3 < _download.length ? offset + 3 : _download.length;
      final data = _download.sublist(offset, end);
      router.ingestFrame('file-download-chunk', <String, dynamic>{
        'transferId': 't1',
        'offset': offset,
        'data': base64Encode(data),
        'eof': end == _download.length,
        if (end == _download.length) 'sha256': fileSha256Hex(_download),
      });
      return true;
    }
    if (type == 'file-upload-chunk') {
      final offset = frame['offset'] as int;
      final data = base64Decode(frame['data'] as String);
      _uploaded.addAll(data);
      router.ingestFrame('file-upload-chunk-accepted', <String, dynamic>{
        'uploadId': 'u1',
        'sessionId': 's',
        'nextOffset': offset + data.length,
      });
      return true;
    }
    return true;
  }
}

void main() {
  group('错误码 → 中文提示', () {
    test('已知文件错误码', () {
      const cases = <String, String>{
        'FILE_404': '文件不存在或不在当前工作区',
        'FILE_NOT_FOUND': '文件不存在或已被移走',
        'FILE_OUTSIDE_ROOTS': '文件不在当前工作区范围内',
        'FORBIDDEN_SCOPE': '当前连接不允许此操作',
        'PROTOCOL': '传输中断',
        'CANCELLED': '已取消',
        'PAYLOAD_TOO_LARGE': '文件超过单帧上限，请改用分块上传',
        'SHA256_MISMATCH': '文件校验失败，内容可能已损坏',
        'NOT_SUPPORTED': '当前主机版本不支持该文件操作',
        'TIMEOUT': '连接异常，请重试',
        'NOT_CONNECTED': '连接异常，请重试',
      };
      for (final entry in cases.entries) {
        expect(
          fileOpErrorMessage(RequestException(entry.key, 'x')),
          entry.value,
          reason: entry.key,
        );
      }
    });

    test('未知错误与取消判定', () {
      expect(
        fileOpErrorMessage(RequestException('WHAT', 'x')),
        '操作失败，请重试',
      );
      expect(fileOpErrorMessage(StateError('boom')), '操作失败，请重试');
      expect(fileOpErrorMessage(const FileOpCancelled()), '已取消');
      expect(fileOpWasCancelled(const FileOpCancelled()), isTrue);
      expect(fileOpWasCancelled(RequestException('CANCELLED', 'x')), isTrue);
      expect(fileOpWasCancelled(RequestException('FILE_404', 'x')), isFalse);
    });
  });

  group('下载进度聚合', () {
    test('偏移、比例、eof sha256 与最终字节', () {
      final progress = FileDownloadProgress(total: 6);
      progress.add(
        DownloadChunk(
          transferId: 't1',
          offset: 0,
          data: Uint8List.fromList(utf8.encode('abc')),
          eof: false,
        ),
      );
      expect(progress.offset, 3);
      expect(progress.fraction, 0.5);

      final expected = fileSha256Hex(utf8.encode('abcdef'));
      progress.add(
        DownloadChunk(
          transferId: 't1',
          offset: 3,
          data: Uint8List.fromList(utf8.encode('def')),
          eof: true,
          sha256: expected,
        ),
      );
      expect(progress.offset, 6);
      expect(progress.fraction, 1.0);
      expect(progress.lastSha256, expected);
      expect(utf8.decode(progress.takeBytes()), 'abcdef');
    });

    test('乱序块判 PROTOCOL', () {
      final progress = FileDownloadProgress(total: 6);
      expect(
        () => progress.add(
          DownloadChunk(
            transferId: 't1',
            offset: 3,
            data: Uint8List.fromList(utf8.encode('def')),
            eof: true,
          ),
        ),
        throwsA(
          isA<RequestException>().having((e) => e.code, 'code', 'PROTOCOL'),
        ),
      );
    });

    test('完整会话进度与结果', () async {
      final gateway = _FakeGateway();
      final session = FileDownloadSession(
        gateway: gateway,
        sessionId: 's',
        path: 'a.txt',
      );
      final offsets = <int>[];
      final result = await session.run(onProgress: (p) => offsets.add(p.offset));
      expect(offsets, [3, 6]);
      expect(utf8.decode(result.bytes), 'abcdef');
      expect(result.name, 'a.txt');
      expect(result.mimeType, 'text/plain');
      expect(session.offset, 6);
      expect(session.isCancelled, isFalse);
    });
  });

  group('上传分块计划', () {
    test('序号、offset、length 与末块截断', () {
      final slices = planUploadChunks(10, 4);
      expect(slices.length, 3);
      expect([for (final s in slices) s.index], [0, 1, 2]);
      expect([for (final s in slices) s.offset], [0, 4, 8]);
      expect([for (final s in slices) s.length], [4, 4, 2]);
      expect([for (final s in slices) s.end], [4, 8, 10]);
    });

    test('空文件与非法参数', () {
      expect(planUploadChunks(0, 4), isEmpty);
      expect(() => planUploadChunks(-1, 4), throwsArgumentError);
      expect(() => planUploadChunks(4, 0), throwsArgumentError);
    });

    test('完整上传的块序号与 offset', () async {
      final gateway = _FakeGateway();
      final task = FileUploadTask(
        gateway: gateway,
        sessionId: 's',
        name: 'up.bin',
        bytes: List<int>.generate(10, (i) => i),
      );
      final progress = <FileUploadProgress>[];
      final completed = await task.run(onProgress: progress.add);
      expect([for (final p in progress) p.sent], [4, 8, 10]);
      expect([for (final p in progress) p.chunkIndex], [1, 2, 3]);
      expect(progress.last.chunkCount, 3);
      expect(progress.last.fraction, 1.0);
      expect(completed.file.bytes, 10);
      expect(completed.receiptId, 'r1');
      expect(task.sent, 10);
      expect(task.completed, isNotNull);
    });
  });

  group('取消后状态', () {
    test('上传未开始即取消', () async {
      final task = FileUploadTask(
        gateway: _FakeGateway(),
        sessionId: 's',
        name: 'x',
        bytes: <int>[1, 2, 3],
      );
      await task.cancel();
      expect(task.isCancelled, isTrue);
      expect(task.completed, isNull);
      await expectLater(task.run(), throwsA(isA<FileOpCancelled>()));
    });

    test('下载未开始即取消', () async {
      final session = FileDownloadSession(
        gateway: _FakeGateway(),
        sessionId: 's',
        path: 'a.txt',
      );
      await session.cancel();
      expect(session.isCancelled, isTrue);
      expect(session.offset, 0);
      await expectLater(session.run(), throwsA(isA<FileOpCancelled>()));
    });
  });

  group('路径工具', () {
    test('文件名校验与同目录新路径', () {
      expect(isValidFileName('a.txt'), isTrue);
      expect(isValidFileName('a/b.txt'), isFalse);
      expect(isValidFileName('..'), isFalse);
      expect(siblingWirePath('dir/a.txt', 'b.txt'), 'dir/b.txt');
      expect(siblingWirePath('a.txt', 'b.txt'), 'b.txt');
      expect(formatFileBytes(0), '0 B');
      expect(formatFileBytes(2048), '2 KB');
    });
  });
}
