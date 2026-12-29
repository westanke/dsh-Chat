// 协议模型 JSON round-trip 测试（宪法 §7：构造 → toJson → fromJson → 字段相等）。
import 'package:dshchat/bridge/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PromptPart.text round-trip', () {
    final p = PromptPart.text('你好 bridge');
    final json = p.toJson();
    expect(json, {'type': 'text', 'text': '你好 bridge'});
    // 模型只出 toJson（客户端不收 PromptPart）；重建走同构构造验证一致。
    final rebuilt = PromptPart.text(json['text'] as String);
    expect(rebuilt.toJson(), json);
  });

  test('MessageDelta.from 提取流式增量', () {
    final d = MessageDelta.from({
      'sessionId': 's1',
      'turn': 2,
      'step': 0,
      'index': 5,
      'kind': 'text',
      'text': 'Hello',
    });
    expect(d.sessionId, 's1');
    expect(d.turn, 2);
    expect(d.index, 5);
    expect(d.kind, 'text');
    expect(d.text, 'Hello');
  });

  test('MessageDelta.from 缺字段容错', () {
    final d = MessageDelta.from({});
    expect(d.sessionId, '');
    expect(d.index, 0);
    expect(d.kind, 'text');
    expect(d.text, '');
  });

  test('MessageCommitted.from round-trip', () {
    final c = MessageCommitted.from({
      'sessionId': 's1',
      'role': 'assistant',
      'seq': 9,
      'turn': 3,
      'step': 0,
    });
    expect(c.role, 'assistant');
    expect(c.seq, 9);
    expect(c.turn, 3);
  });

  test('HistoryPage.fromEvents 装配 user+assistant', () {
    final page = HistoryPage.fromEvents([
      {
        'event': {
          'type': 'user/message',
          'seq': 1,
          'data': {'content': 'hi'},
        },
      },
      {
        'event': {
          'type': 'assistant/message',
          'seq': 2,
          'data': {
            'content': [
              {'type': 'reasoning', 'text': 'thinking...'},
              {'type': 'text', 'text': '# Title'},
            ],
          },
        },
      },
      {
        'event': {
          'type': 'tool/message',
          'seq': 3,
          'data': {},
        },
      },
    ]);
    expect(page.items.length, 2);
    expect(page.items[0].role, 'user');
    expect(page.items[0].text, 'hi');
    expect(page.items[1].role, 'assistant');
    expect(page.items[1].reasoning, 'thinking...');
    expect(page.items[1].text, '# Title');
  });

  test('HistoryPage.fromEvents 记录轮真实起止（问题 4）', () {
    final page = HistoryPage.fromEvents([
      {
        'event': {
          'type': 'user/message',
          'seq': 1,
          'time': 1000,
          'data': {'content': '问'},
        },
      },
      {
        'event': {
          'type': 'tool/call',
          'seq': 2,
          'time': 1500,
          'data': {'name': 'bash', 'arguments': '{}', 'callId': 'c1'},
        },
      },
      {
        'event': {
          'type': 'tool/result',
          'seq': 3,
          'time': 2500,
          'data': {
            'message': {
              'toolCallId': 'c1',
              'content': [
                {'type': 'text', 'text': 'ok'},
              ],
            },
          },
        },
      },
      {
        'event': {
          'type': 'turn/end',
          'seq': 4,
          'time': 9000,
          'data': {
            'reason': {'kind': 'completed'},
          },
        },
      },
    ]);
    expect(page.items.last.turnStartedAt, 1000);
    expect(page.items.last.turnFinishedAt, 9000);
  });

  test('HistoryPage.fromEvents 把注入上下文装配成 role=context', () {
    final page = HistoryPage.fromEvents([
      {
        'event': {
          'type': 'user/message',
          'seq': 9,
          'data': {
            'content': [{'type': 'text', 'text': 'real question'}],
            'source': {'kind': 'user'},
          },
        },
      },
      {
        'event': {
          'type': 'user/message',
          'seq': 10,
          'data': {
            'content': [{'type': 'text', 'text': 'Current runtime context...'}],
            'source': {'kind': 'runtime-context', 'form': 'snapshot'},
          },
        },
      },
      {
        'event': {
          'type': 'user/message',
          'seq': 11,
          'data': {
            'content': [{'type': 'text', 'text': '<available_skills>...'}],
            'source': {'kind': 'skill-catalog', 'form': 'catalog'},
          },
        },
      },
      {
        'event': {
          'type': 'user/message',
          'seq': 12,
          'data': {
            'content': [{'type': 'text', 'text': 'Time sampled...'}],
            'source': {'kind': 'time-context', 'form': 'snapshot'},
          },
        },
      },
    ]);
    // 2026-12-29：注入上下文不再丢弃，全部产出 role=context（UI 默认折叠）。
    expect(page.items.map((m) => m.role).toList(), [
      'user',
      'context',
      'context',
      'context',
    ]);
    expect(page.items.map((m) => m.seq).toList(), [9, 10, 11, 12]);
    // 真实用户消息仍是 user 气泡，文本不动。
    expect(page.items[0].isUser, isTrue);
    expect(page.items[0].text, 'real question');
    expect(page.items[0].contextSource, isNull);
    // 上下文正文完整保留，source.kind / form 挂在消息上。
    expect(page.items[1].text, 'Current runtime context...');
    expect(page.items[1].isContext, isTrue);
    expect(page.items[1].contextSource?.kind, 'runtime-context');
    expect(page.items[1].contextSource?.form, 'snapshot');
    expect(page.items[2].text, '<available_skills>...');
    expect(page.items[2].contextSource?.kind, 'skill-catalog');
    expect(page.items[2].contextSource?.form, 'catalog');
    expect(page.items[3].text, 'Time sampled...');
    expect(page.items[3].contextSource?.kind, 'time-context');
  });

  test('HistoryPage.fromEvents assistant message.content 包装（内核实测形状）', () {
    final page = HistoryPage.fromEvents([
      {
        'event': {
          'type': 'assistant/message',
          'seq': 9,
          'data': {
            'turn': 1,
            'step': 1,
            'message': {
              'role': 'assistant',
              'content': [
                {'type': 'reasoning', 'text': 'think wrapped'},
                {'type': 'text', 'text': '## wrapped body'},
              ],
            },
          },
        },
      },
    ]);
    expect(page.items.length, 1);
    expect(page.items[0].role, 'assistant');
    expect(page.items[0].reasoning, 'think wrapped');
    expect(page.items[0].text, '## wrapped body');
  });

  test('DshSession.displayTitle 兜底', () {
    final blank = DshSession.fromJson({
      'id': 'a1', 'rootId': 'r1', 'cwd': '/x',
      'updatedAt': 0, 'running': false, 'blank': true,
    });
    expect(blank.displayTitle, '新对话');
    final titled = DshSession.fromJson({
      'id': 'a2', 'rootId': 'r1', 'cwd': '/x',
      'updatedAt': 0, 'running': false, 'blank': false, 'title': 'Demo',
    });
    expect(titled.displayTitle, 'Demo');
  });

  test('ContentParts.from 字符串与数组双形态', () {
    expect(ContentParts.from('plain').text, 'plain');
    final arr = ContentParts.from([
      {'type': 'text', 'text': 'a'},
      {'type': 'text', 'text': 'b'},
    ]);
    expect(arr.text, 'a\nb');
  });

  test('toolPhrases 按工具名给官方措辞', () {
    expect(toolPhrases('edit', null), ['修改了文件']);
    expect(toolPhrases('write', null), ['已写入文件']);
    expect(toolPhrases('read', null), ['读取了文件']);
    expect(toolPhrases('bash', null), ['执行了命令']);
    expect(toolPhrases('grep', null), ['搜索了内容']);
    expect(toolPhrases('glob', null), ['搜索了文件']);
    expect(toolPhrases('web_search', null), ['已搜索网页']);
    expect(toolPhrases('mcp__chart__render', null), ['调用了 chart · render']);
    expect(toolPhrases('some_new_tool', null), ['some_new_tool']);
  });

  test('toolPhrases run_code 扫参数组合出多短语', () {
    final phrases = toolPhrases(
      'run_code',
      '{"code":"await tools.bash(...); await tools.edit(...);"}',
    );
    expect(phrases.first, '运行了代码');
    expect(phrases, contains('执行了命令'));
    expect(phrases, contains('修改了文件'));
    // 去重：同一个 needle 出现两次也只加一遍。
    final dup = toolPhrases('run_code', 'tools.bash tools.bash');
    expect(dup.where((p) => p == '执行了命令').length, 1);
  });

  test('toolSummary 取首个有意义字段的首行', () {
    expect(toolSummary('{"file_path":"/a/b.dart","content":"x"}'), '/a/b.dart');
    expect(toolSummary('{"description":"跑测试\\n第二行"}'), '跑测试');
    expect(toolSummary('{"command":"ls -la"}'), 'ls -la');
    expect(toolSummary('not json'), isNull);
    expect(toolSummary(null), isNull);
  });

  test('toolPhrases 真机反馈后新增的中文措辞（2026-11-04）', () {
    expect(toolPhrases('read_image', null), ['读取了图片']);
    expect(toolPhrases('memory', null), ['记录了记忆']);
    expect(toolPhrases('job_output', null), ['查看了任务输出']);
    expect(toolPhrases('adb_ui', null), ['检查了手机界面']);
    expect(toolPhrases('working_directory', null), ['切换了工作目录']);
    expect(toolPhrases('todo_write', null), ['更新了任务清单']);
    expect(toolPhrases('update_goal', null), ['更新了目标']);
    expect(toolPhrases('subagent', null), ['派出了子任务']);
    expect(toolPhrases('ask_user_question', null), ['向用户提问']);
  });

  test('toolResultText：text 段拼接、image 占位、空兜底', () {
    expect(
      toolResultText([
        {'type': 'text', 'text': '第一行'},
        {'type': 'text', 'text': '第二行'},
      ]),
      '第一行\n第二行',
    );
    expect(toolResultText([{'type': 'image'}]), '[图片]');
    expect(
      toolResultText([
        {'type': 'image'},
        {'type': 'text', 'text': '图说'},
      ]),
      '图说',
    );
    expect(toolResultText('纯字符串'), '纯字符串');
    expect(toolResultText([{'type': 'text', 'text': '   '}]), isNull);
    expect(toolResultText(null), isNull);
    expect(toolResultText([]), isNull);
  });

  test('过程组：tool/result 的正文进入 ToolCallInfo.resultText（详情可查看）', () {
    final page = HistoryPage.fromEvents([
      {
        'type': 'tool/call',
        'time': 1000,
        'data': {
          'callId': 'c1',
          'name': 'bash',
          'arguments': '{"command":"ls -la"}',
        },
      },
      {
        'type': 'tool/result',
        'time': 2500,
        'data': {
          'message': {
            'toolCallId': 'c1',
            'isError': false,
            'content': [
              {'type': 'text', 'text': 'file1.dart\nfile2.dart'},
            ],
          },
        },
      },
    ]);
    final groups = page.items.where((m) => m.isProcess).toList();
    expect(groups, hasLength(1));
    final call = groups.first.toolCalls.single;
    expect(call.resultText, 'file1.dart\nfile2.dart');
    expect(call.rawArguments, '{"command":"ls -la"}');
    expect(call.durationMs, 1500);
    expect(call.failed, isFalse);
  });

  test('过程组：失败的 tool/result 保留错误正文与 failed 标记', () {
    final page = HistoryPage.fromEvents([
      {
        'type': 'tool/call',
        'time': 1000,
        'data': {'callId': 'c2', 'name': 'bash', 'arguments': '{}'},
      },
      {
        'type': 'tool/result',
        'time': 1200,
        'data': {
          'message': {
            'toolCallId': 'c2',
            'isError': true,
            'content': [
              {'type': 'text', 'text': 'command not found: foo'},
            ],
          },
        },
      },
    ]);
    final groups = page.items.where((m) => m.isProcess).toList();
    final call = groups.first.toolCalls.single;
    expect(call.failed, isTrue);
    expect(call.resultText, 'command not found: foo');
  });

  test('过程组：空正文的 assistant 消息不劈碎工具调用', () {
    final page = HistoryPage.fromEvents([
      {
        'event': {
          'type': 'user/message', 'seq': 1, 'time': 1000,
          'data': {'content': 'go', 'source': {'kind': 'user'}},
        },
      },
      // 三条只含 reasoning + tool-call、没有正文的 assistant 消息。
      for (var i = 0; i < 3; i++)
        {
          'event': {
            'type': 'assistant/message', 'seq': 2 + i, 'time': 2000 + i,
            'data': {
              'message': {
                'content': [
                  {'type': 'reasoning', 'text': 'thinking'},
                  {
                    'type': 'tool-call', 'id': 'c$i', 'name': 'bash',
                    'arguments': '{"command":"ls"}',
                  },
                ],
              },
            },
          },
        },
      {
        'event': {
          'type': 'assistant/message', 'seq': 9, 'time': 3000,
          'data': {
            'message': {
              'content': [{'type': 'text', 'text': 'done'}],
            },
          },
        },
      },
    ]);
    // user + 一个过程组 + assistant 正文 = 3 项（而不是 5 项）。
    expect(page.items.length, 3);
    expect(page.items[0].role, 'user');
    expect(page.items[1].isProcess, isTrue);
    expect(page.items[1].toolCalls.length, 3);
    expect(page.items[1].phraseText, '执行了命令');
    // 思考与工具按到达顺序混排：每条 assistant 消息是「思考在前、工具在后」
    // 交替出现，所以序列应是 thought-2/c0/thought-3/c1/thought-4/c2。
    expect(
      page.items[1].processRows.map((r) => r.callId).toList(),
      ['thought-2', 'c0', 'thought-3', 'c1', 'thought-4', 'c2'],
    );
    expect(page.items[2].role, 'assistant');
    expect(page.items[2].text, 'done');
  });

  test('过程组：tool/call + tool/result 按 callId 合并并算耗时', () {
    final page = HistoryPage.fromEvents([
      {
        'event': {
          'type': 'tool/call', 'seq': 1, 'time': 1000,
          'data': {'callId': 'c1', 'name': 'write', 'arguments': '{"file_path":"/x.dart"}'},
        },
      },
      {
        'event': {
          'type': 'tool/result', 'seq': 2, 'time': 1500,
          'data': {
            'message': {'toolCallId': 'c1', 'isError': false},
          },
        },
      },
    ]);
    expect(page.items.length, 1);
    final g = page.items.first;
    expect(g.isProcess, isTrue);
    expect(g.toolCalls.single.phrase, '已写入文件');
    expect(g.toolCalls.single.summary, '/x.dart');
    expect(g.toolCalls.single.durationMs, 500);
    expect(g.toolCalls.single.failed, isFalse);
  });

  test('过程组：失败结果标记 failed，phraseText 去重并截断', () {
    final page = HistoryPage.fromEvents([
      for (final (i, name) in ['bash', 'bash', 'edit', 'read', 'grep'].indexed)
        {
          'event': {
            'type': 'tool/call', 'seq': i, 'time': 1000 + i,
            'data': {'callId': 'c$i', 'name': name, 'arguments': '{}'},
          },
        },
      {
        'event': {
          'type': 'tool/result', 'seq': 99, 'time': 2000,
          'data': {
            'message': {'toolCallId': 'c0', 'isError': true},
          },
        },
      },
    ]);
    final g = page.items.single;
    expect(g.toolCalls.length, 5);
    expect(g.toolCalls.first.failed, isTrue);
    // 去重后：执行了命令，修改了文件，读取了文件 … 超过 3 个加「等」。
    expect(g.phraseText, '执行了命令，修改了文件，读取了文件 等');
  });

  test('ChatMessage.durationMs 时钟倒退与缺端返回 null', () {
    expect(ChatMessage(role: 'process', text: '', startedAt: 100, finishedAt: 500).durationMs, 400);
    expect(ChatMessage(role: 'process', text: '', startedAt: 500, finishedAt: 100).durationMs, isNull);
    expect(ChatMessage(role: 'process', text: '', startedAt: 100).durationMs, isNull);
    expect(ChatMessage(role: 'process', text: '', startedAt: 100, finishedAt: 100).durationMs, isNull);
  });

  test('过程组：同一 callId 在内嵌块与独立事件里各出现一次时不重复', () {
    // 内核实测行为：assistant/message 的 content 里有 tool-call 块，
    // 同时还有一条独立的 tool/call 事件（同 callId）—— 必须只算一次。
    final page = HistoryPage.fromEvents([
      {
        'event': {
          'type': 'assistant/message', 'seq': 1, 'time': 1000,
          'data': {
            'message': {
              'content': [
                {'type': 'reasoning', 'text': 'think'},
                {
                  'type': 'tool-call', 'id': 'call_a', 'name': 'bash',
                  'arguments': '{"description":"List dir"}',
                },
              ],
            },
          },
        },
      },
      {
        'event': {
          'type': 'tool/call', 'seq': 2, 'time': 1001,
          'data': {'callId': 'call_a', 'name': 'bash', 'arguments': '{"description":"List dir"}'},
        },
      },
      {
        'event': {
          'type': 'tool/result', 'seq': 3, 'time': 1200,
          'data': {
            'message': {'toolCallId': 'call_a', 'isError': false},
          },
        },
      },
    ]);
    final g = page.items.single;
    expect(g.toolCalls.length, 1, reason: '同一次调用只能有一条');
    expect(g.toolCalls.single.callId, 'call_a');
    expect(g.toolCalls.single.phrase, '执行了命令');
    expect(g.toolCalls.single.summary, 'List dir');
    expect(g.toolCalls.single.durationMs, 199);
  });

  test('turn/end error → role=error 消息（限流/额度失败要显示出来）', () {
    final page = HistoryPage.fromEvents([
      {
        'event': {
          'type': 'user/message', 'seq': 1, 'time': 1000,
          'data': {
            'source': {'kind': 'user'},
            'content': [{'type': 'text', 'text': 'hi'}],
          },
        },
      },
      {
        'event': {
          'type': 'turn/end', 'seq': 2, 'time': 1500,
          'data': {
            'turn': 1,
            'reason': {
              'kind': 'error',
              'error': {'message': '模型限流中', 'code': 'QUOTA_EXCEEDED'},
            },
          },
        },
      },
    ]);
    expect(page.items.length, 2);
    expect(page.items[0].role, 'user');
    expect(page.items[1].role, 'error');
    expect(page.items[1].isError, isTrue);
    expect(page.items[1].text, '模型限流中');
  });

  test('DeliverableFile.name 取路径最后一段（md 渲染页标题用）', () {
    final f = DeliverableFile.fromJson({
      'path': '/home/u/reports/周报 2026.md',
      'description': '含中文与空格',
    });
    expect(f.name, '周报 2026.md');
    expect(f.description, '含中文与空格');
  });

  // ---- 桥 v2.11.0 适配（issue #1）----

  test('SessionWaitResult round-trip（session/wait，reason 三枚举原样保留）', () {
    final w = SessionWaitResult(
      reason: 'input-required',
      state: {'cursor': 42, 'running': true, 'queue': null, 'pendingInput': 'approval'},
      output: {'records': <Map<String, dynamic>>[], 'truncated': false},
    );
    final json = w.toJson();
    final rebuilt = SessionWaitResult.fromJson(json);
    expect(rebuilt.reason, 'input-required');
    expect(rebuilt.state['cursor'], 42);
    expect(rebuilt.state['pendingInput'], 'approval');
    expect((rebuilt.output['records'] as List).isEmpty, true);
    expect(rebuilt.toJson(), json);
  });

  test('SessionWaitResult.from 宽容解析（缺 state/output 回空表）', () {
    final w = SessionWaitResult.fromJson({'reason': 'timeout'});
    expect(w.reason, 'timeout');
    expect(w.state.isEmpty, true);
    expect(w.output.isEmpty, true);
  });

  test('SlashCommand.from 解析 definitionId/builtin（v2.11.0 新字段）', () {
    final c = SlashCommand.from({
      'name': '/goal',
      'description': '设定目标',
      'definitionId': 'dsh.goal',
      'builtin': true,
    });
    expect(c.name, 'goal');
    expect(c.definitionId, 'dsh.goal');
    expect(c.builtin, true);
    // 旧桥缺省：宽容回 null/false
    final legacy = SlashCommand.from({'name': 'model', 'description': ''});
    expect(legacy.definitionId, isNull);
    expect(legacy.builtin, false);
  });

  test('SlashCommandList builtinTokens + matching 中文过滤（命令面板本地化）', () {
    final list = SlashCommandList.from({
      'commands': [
        {'name': 'goal', 'description': 'd', 'builtin': true},
        {'name': 'model', 'description': 'd'},
        {'name': 'compact', 'description': 'd', 'builtin': true},
      ],
      'builtinTokens': {
        'goal': {'en': 'goal', 'zh': '目标'},
        'plan': {'en': 'plan', 'zh': '计划'},
        'compact': {'en': 'compact', 'zh': '压缩'},
      },
    });
    expect(list.builtinTokens['goal']?.zh, '目标');
    // zh 别名前缀过滤：敲「目」命中 /goal，不命中其它
    expect(list.matching('目').map((c) => c.name), ['goal']);
    expect(list.matching('压缩').map((c) => c.name), ['compact']);
    // en 别名照旧
    expect(list.matching('com').map((c) => c.name), ['compact']);
    // 裸名前缀照旧
    expect(list.matching('mo').map((c) => c.name), ['model']);
    // 空片段回全量（不截断）
    expect(list.matching('').length, 3);
    // 无 builtinTokens 的旧桥：matching 退化为仅前缀，不炸
    final legacy = SlashCommandList.from({
      'commands': [
        {'name': 'goal', 'description': 'd'},
      ],
    });
    expect(legacy.matching('目'), isEmpty);
  });
}
