/// 生成文件卡「⋯」操作面板：入口显隐（能力位）与两个写操作的帧。
///
/// 2026-12-03 改版：卡片上的「⋯」从旧的内联菜单换成 `file_ops_sheet.dart`，
/// 显隐改成按**能力位**（`file-write-v1` / `file-trash-v1` …）判断，而不是按帧。
/// 旧断言（按 file-rename / file-delete 帧显隐、旧文案「移到回收站」直接出现在
/// 列表里）已随实现一起废弃，这里按新口径重写，避免留下假绿的用例。
library;

import 'package:dshchat/bridge/capabilities.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_artifact_card.dart';
import 'package:dshchat/ui/turn_changes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeGateway extends GatewayClient {
  _FakeGateway({Set<String> caps = const {}}) : super(baseUrl: 'http://127.0.0.1:1') {
    capabilities = [
      DsCapabilities.fileBrowse,
      DsCapabilities.fileWrite,
      DsCapabilities.fileTrash,
      ...caps,
    ];
  }

  final List<({String type, Map<String, dynamic> payload})> requests = [];
  RequestException? error;

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    requests.add((type: type, payload: Map<String, dynamic>.from(payload)));
    final e = error;
    if (e != null) throw e;
    // root-resolve 帧的应答（rename/delete 都先归一再发帧）。
    if (type == 'root-resolve') {
      return <String, dynamic>{
        'rootId': 'root-9',
        'path': 'notes.md',
        'absolutePath': '/w/notes.md',
        'kind': 'file',
      };
    }
    return <String, dynamic>{'ok': true};
  }

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) => request(type, payload);
}

ArtifactFile _artifact(String path) =>
    ArtifactFile(path: path, kind: ArtifactKind.markdown);

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(
    body: SizedBox(width: 360, child: SingleChildScrollView(child: child)),
  ),
);

ArtifactCard _card(_FakeGateway gw, {String? rootId = 'root-9'}) => ArtifactCard(
  colors: DsColors(false),
  files: [_artifact('notes.md')],
  gateway: gw,
  rootId: rootId,
);

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.more_horiz));
  await tester.pumpAndSettle();
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('打开/复制/分享三个基础项始终在', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_host(_card(_FakeGateway())));
    await tester.pumpAndSettle();
    await _openMenu(tester);

    expect(find.text('打开 / 预览'), findsOneWidget);
    expect(find.text('复制路径'), findsOneWidget);
    expect(find.text('分享文件'), findsOneWidget);
  });

  testWidgets('有 file-write 位 → 出现重命名与删除（移到回收站）', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_host(_card(_FakeGateway())));
    await tester.pumpAndSettle();
    await _openMenu(tester);

    expect(find.text('重命名'), findsOneWidget);
    expect(find.text('删除（移到回收站）'), findsOneWidget);
  });

  testWidgets('有 file-trash 位 → 出现回收站入口', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_host(_card(_FakeGateway())));
    await tester.pumpAndSettle();
    await _openMenu(tester);

    expect(find.text('回收站'), findsOneWidget);
  });

  testWidgets('重命名：对话框预填原名，保存后发 file-rename', (tester) async {
    _phone(tester);
    final gw = _FakeGateway();
    await tester.pumpWidget(_host(_card(gw)));
    await tester.pumpAndSettle();
    await _openMenu(tester);
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();

    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.controller.text, 'notes.md');

    await tester.enterText(find.byType(TextField), 'renamed.md');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(gw.requests.map((r) => r.type), ['file-rename']);
    final rename = gw.requests.lastWhere((r) => r.type == 'file-rename');
    expect(rename.payload['from'], 'notes.md');
    expect(rename.payload['to'], 'renamed.md');
    expect(rename.payload['rootId'], 'root-9');
    expect(find.textContaining('已重命名'), findsOneWidget);
  });

  testWidgets('删除：二次确认后发 file-delete', (tester) async {
    _phone(tester);
    final gw = _FakeGateway();
    await tester.pumpWidget(_host(_card(gw)));
    await tester.pumpAndSettle();
    await _openMenu(tester);

    await tester.tap(find.text('删除（移到回收站）'));
    await tester.pumpAndSettle();
    expect(find.text('移到回收站？'), findsOneWidget);
    expect(gw.requests, isEmpty);

    await tester.tap(find.text('移到回收站').last);
    await tester.pumpAndSettle();

    expect(gw.requests.map((r) => r.type), ['file-delete']);
    final del = gw.requests.lastWhere((r) => r.type == 'file-delete');
    expect(del.payload['path'], 'notes.md');
    expect(del.payload['rootId'], 'root-9');
  });

  testWidgets('删除失败 → 面板里给错误，不误报成功', (tester) async {
    _phone(tester);
    final gw = _FakeGateway()
      ..error = RequestException('FILE_404', '文件不存在或不在当前工作区');
    await tester.pumpWidget(_host(_card(gw)));
    await tester.pumpAndSettle();
    await _openMenu(tester);

    await tester.tap(find.text('删除（移到回收站）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移到回收站').last);
    await tester.pumpAndSettle();

    expect(find.textContaining('文件不存在或不在当前工作区'), findsWidgets);
    expect(find.textContaining('已移入回收站'), findsNothing);
  });
}
