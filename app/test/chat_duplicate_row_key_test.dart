// 行 key 必须唯一：重复键会让同一个 GlobalKey 挂到两处，整页跟着躺。
//
// 2026-12-12 真机（鸿蒙）现场：聊天页出现暗红/灰的错误块、之后每帧都撞
// `_InactiveElements.remove` / `_activateRecursively` 断言，只能重启 App。
// 日志里第一次报的是「Duplicate GlobalKey detected in widget tree」，
// 撞的 key 是 `ar1499`（生成文件卡）与 `sth`（流式思考行）。
//
// 触发路径：同一轮的消息在过渡期出现两份（本地回声 + 历史快照），
// `turnsOf` 于是切出两个 anchorSeq 相同的轮，轮尾的 `ChangeCardRow` /
// `ArtifactCardRow` 拿到同一个 `ch…` / `ar…` key；列表侧 `_rowKeys` 按 key
// 缓存 GlobalKey，两行就共用了同一个 GlobalKey。
//
// 口径：`deriveRows` 末尾去重（先到先得），用例把这条钉死。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/design/app_settings.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_list.dart';
import 'package:dshchat/ui/chat_rows.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

ChatMessage _user(int seq) => ChatMessage(role: 'user', text: '改一下', seq: seq);

ChatMessage _process(int seq) => ChatMessage(
  role: 'process',
  text: '',
  seq: seq,
  toolCalls: [
    ToolCallInfo(
      callId: 'c$seq',
      name: 'write',
      phrases: const [],
      summary: 'write',
      failed: false,
      rawArguments: '{"file_path":"/w/new.dart","content":"line1\\nline2"}',
      meta: const {'operation': 'create', 'path': '/w/new.dart', 'diffs': []},
    ),
  ],
);

ChatMessage _assistant(int seq) => ChatMessage(role: 'assistant', text: '好了', seq: seq);

/// 两轮的 user 消息 seq 相同 —— 过渡期「本地回声 + 历史快照」并存的形状。
List<ChatMessage> _duplicatedTurnMessages() => [
  _user(5),
  _process(6),
  _assistant(7),
  _user(5),
  _process(8),
  _assistant(9),
];

ChatRowsInput _input(List<ChatMessage> messages) => ChatRowsInput(
  messages: messages,
  folded: FoldedReplies.all,
  streaming: false,
  hasMoreHistory: false,
  historyTruncated: false,
  streamingProcess: null,
  streamReasoning: '',
  maxTokensNotice: false,
  linkError: null,
);

void main() {
  test('重复轮：轮尾两张卡的去重后 key 唯一', () {
    final rows = deriveRows(_input(_duplicatedTurnMessages()));
    final keys = rows.map((r) => r.key).toList();
    expect(keys.toSet().length, keys.length, reason: '行 key 必须唯一');

    // 两轮产出同一个 anchorSeq（都是 5），只保留先到的那一份。
    expect(rows.whereType<ChangeCardRow>().length, 1);
    expect(rows.whereType<ArtifactCardRow>().length, 1);
    expect(rows.whereType<ChangeCardRow>().single.key, 'ch5');
  });

  testWidgets('重复轮：列表不会把同一个 GlobalKey 挂两处', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.62;
    addTearDown(tester.view.reset);

    final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
    state.sessionId = 's1';
    state.messages = _duplicatedTurnMessages();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ChatList(state: state, colors: DsColors(false))),
      ),
    );
    await tester.pump();

    // 还原去重前：这里会抛
    // `Duplicate GlobalKey detected in widget tree`（finalizeTree 阶段）。
    expect(tester.takeException(), isNull);
  });
}
