/// 二进制图片上传接入发送链路（2026-12-11）。
///
/// `image_transfer.dart` 的 `uploadImageBinary` 之前**没有任何调用方**，图一律走
/// `PromptPart.image` 内联 base64，超 1 MiB 就把整条消息切到 REST。接上之后：
/// 字节走二进制帧，消息里只带 `{type:'file', receiptId}`。
///
/// 这里锁三件事：
/// 1. 没有通道时**不试探**（不发 open 帧），直接走内联；
/// 2. 有通道但宿主不收流式图（`fallback: 'inline-base64'`）时回落内联，不当失败；
/// 3. 二进制成功时消息里**只有 file 块**，不再有 image 块（否则同一张图发两遍）。
///
/// 注：完整的 open→chunk→finish 逐块往返由 `image_transfer_test.dart` 用帧流覆盖；
/// 本文件只测「发送链路怎么选路」。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dshchat/bridge/capabilities.dart';
import 'package:dshchat/bridge/content.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/image_transfer.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 桥的 imageId 是 UUID（二进制帧头要把它压成 16 字节）。
const String _imageId = '11111111-2222-3333-4444-555555555555';

class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:3090') {
    capabilities = <String>[
      DsCapabilities.imageBinary,
      DsCapabilities.binaryFraming,
    ];
    maxFrameBytes = 8 * 1024 * 1024;
  }

  final List<List<dynamic>> sentContents = <List<dynamic>>[];
  final List<String> frameTypes = <String>[];

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    frameTypes.add(type);
    switch (type) {
      case 'session-create':
        return <String, dynamic>{'sessionId': 'sess-1'};
      case 'message':
        final content = payload['content'];
        if (content is List) sentContents.add(content);
        return <String, dynamic>{'sessionId': 'sess-1', 'messageId': 'm1'};
    }
    return <String, dynamic>{};
  }

}

/// 二进制上传走的是「发块 → 等确认帧」，而确认帧走 `rawFrames` 广播，
/// 测试替身没法从外面注入。所以这里只验**选路**：让 `request` 直接回放
/// 桥的 `image-upload-completed`，其余（逐块往返）由
/// `image_transfer_test.dart` 覆盖。
ImageUploadCompleted _completed({
  String? receiptId,
  String? fallback,
}) => ImageUploadCompleted(
  imageId: _imageId,
  sessionId: 'sess-1',
  name: 'a.png',
  mediaType: 'image/png',
  bytes: 16,
  sha256: 'x',
  receiptId: receiptId,
  fallback: fallback,
);

PromptPart _img() => PromptPart.image(
  'image/png',
  base64Encode(Uint8List.fromList(List<int>.filled(16, 7))),
  name: 'a.png',
);

List<String> _types(List<dynamic> content) =>
    content.map((p) => (p as Map)['type'] as String).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('二进制成功：消息里只有 file 块，没有 image 块', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw)
      ..uploadImage = (bytes, {required sessionId, required name, required mediaType}) async {
        gw.frameTypes.add('uploadImageBinary');
        return _completed(receiptId: 'rcpt-1');
      };
    addTearDown(state.dispose);

    await state.send('看图', imageParts: <PromptPart>[_img()]);

    expect(gw.sentContents, hasLength(1));
    expect(_types(gw.sentContents.single), <String>['text', 'file']);
    expect((gw.sentContents.single[1] as Map)['receiptId'], 'rcpt-1');
    gw.dispose();
  });

  test('多张图逐张走二进制，顺序保持', () async {
    final gw = _FakeGateway();
    var n = 0;
    final state = ChatState(gw)
      ..uploadImage = (bytes, {required sessionId, required name, required mediaType}) async {
        gw.frameTypes.add('uploadImageBinary');
        return _completed(receiptId: 'rcpt-${++n}');
      };
    addTearDown(state.dispose);

    await state.send('两张', imageParts: <PromptPart>[_img(), _img()]);

    expect(_types(gw.sentContents.single), <String>['text', 'file', 'file']);
    expect(
      gw.frameTypes.where((t) => t == 'uploadImageBinary'),
      hasLength(2),
    );
    gw.dispose();
  });

  test('桥回 fallback=inline-base64：回落内联，消息里是 image 块', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw)
      ..uploadImage = (bytes, {required sessionId, required name, required mediaType}) async =>
          _completed(fallback: 'inline-base64');
    addTearDown(state.dispose);

    await state.send('看图', imageParts: <PromptPart>[_img()]);

    expect(_types(gw.sentContents.single), <String>['text', 'image']);
    gw.dispose();
  });

  test('桥回成功但没给 receiptId：回落内联，别发一个空 file 块', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw)
      ..uploadImage = (bytes, {required sessionId, required name, required mediaType}) async =>
          _completed();
    addTearDown(state.dispose);

    await state.send('看图', imageParts: <PromptPart>[_img()]);

    expect(_types(gw.sentContents.single), <String>['text', 'image']);
    gw.dispose();
  });

  test('没有二进制通道时不试探，直接内联', () async {
    final gw = _FakeGateway()..capabilities = <String>[];
    final state = ChatState(gw);
    addTearDown(state.dispose);

    await state.send('看图', imageParts: <PromptPart>[_img()]);

    expect(_types(gw.sentContents.single), <String>['text', 'image']);
    expect(
      gw.frameTypes.where((t) => t == 'uploadImageBinary'),
      isEmpty,
      reason: '没通道就不该试探性发 open 帧',
    );
    gw.dispose();
  });
}
