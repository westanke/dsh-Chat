// 用户附件回显（2026-12-12 真机：「我发出去文件了，我自己看不到」）。
// 三层都测：① content 解析认 `type:'file'`；② 纯文件消息 text 空但 files 非空
// （装配层据此保留这条消息）；③ 卡片真把名字/大小画出来、时间行只属于用户消息。
import 'package:dshchat/bridge/content.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/message_attachment.dart';
import 'package:dshchat/ui/message_time.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const colors = DsColors(false);

Future<void> _pump(WidgetTester tester, Widget child) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  test('type:file 块解析成 ContentFileRef（名字与字节数都在）', () {
    final parts = ContentParts.from([
      {'type': 'text', 'text': '收到文件了吗'},
      {
        'type': 'file',
        'attachment': {
          'attachmentId': 'sha256:abc123',
          'name': '粘贴-20261212-2152.txt',
          'bytes': 20000,
        },
      },
    ]);
    expect(parts.files, hasLength(1));
    final ref = parts.files.single;
    expect(ref.name, '粘贴-20261212-2152.txt');
    expect(ref.bytes, 20000);
    expect(ref.attachmentId, 'sha256:abc123');
    expect(ref.isValid, isTrue);
    expect(ref.displayName, '粘贴-20261212-2152.txt');
  });

  test('纯文件消息：text 为空但 files 不为空（装配层据此保留这条消息）', () {
    final parts = ContentParts.from([
      {
        'type': 'file',
        'attachment': {
          'attachmentId': 'sha256:def456',
          'name': 'report.pdf',
          'bytes': 4096,
        },
      },
    ]);
    expect(parts.text, isEmpty);
    expect(parts.images, isEmpty);
    expect(parts.files, isNotEmpty);
    expect(parts.text.isNotEmpty || parts.files.isNotEmpty, isTrue);
  });

  test('没有 attachment 的畸形 file 块被忽略，不炸解析', () {
    final parts = ContentParts.from([
      {'type': 'file'},
      {'type': 'file', 'attachment': 'oops'},
      {
        'type': 'file',
        'attachment': {'name': 'a.txt', 'bytes': 1},
      },
    ]);
    // 第三条只有名字（attachmentId 缺）：isValid 仍真（名字够画卡）。
    expect(parts.files, hasLength(1));
    expect(parts.files.single.displayName, 'a.txt');
  });

  test('附件卡副标题的大小写法', () {
    expect(formatAttachmentBytes(0), '');
    expect(formatAttachmentBytes(512), '512 B');
    expect(formatAttachmentBytes(20 * 1024), '20 KB');
    expect(formatAttachmentBytes(3 * 1024 * 1024), '3.0 MB');
  });

  testWidgets('附件卡画出文件名与大小', (tester) async {
    await _pump(
      tester,
      const DsAttachmentCard(
        ref: ContentFileRef(
          attachmentId: 'sha256:abc',
          name: '粘贴-20261212-2152.txt',
          bytes: 20480,
        ),
        colors: colors,
      ),
    );
    expect(find.text('粘贴-20261212-2152.txt'), findsOneWidget);
    expect(find.text('20 KB'), findsOneWidget);
    expect(find.byIcon(Icons.insert_drive_file_outlined), findsOneWidget);
  });

  testWidgets('时间行右对齐、文案跟着 messageTimeLabel 走', (tester) async {
    // 用「今天」的 09:05 造数据：写死 2026-12-12 的话，跨过零点就变成「昨天 09:05」，
    // 用例会在午夜后必挂（2026-12-13 00:1x 实测）。
    final now = DateTime.now();
    final at = DateTime(now.year, now.month, now.day, 9, 5).millisecondsSinceEpoch;
    final label = messageTimeLabel(at, now: now);
    await _pump(tester, MessageTimeLabel(at: at, colors: colors));
    expect(find.text(label), findsOneWidget);
    final align = tester.widget<Align>(
      find.ancestor(of: find.text(label), matching: find.byType(Align)).first,
    );
    expect(align.alignment, Alignment.centerRight);
  });
}
