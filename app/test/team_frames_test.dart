/// 智能体团队 / 子会话目录帧（`agent-team` / `subagents`）的 JSON 往返与
/// 解析容错单测。
///
/// 事实来源：bridge `src/host/ws-team.ts`（2026-12-03 HEAD）。
/// 这里守两件最容易把「不可用」误读成「空团队」的事：
/// - `projectionState != ready` 时正文可以完全缺席（migration-required）
///   或为 null（unavailable），`isReady` 必须为 false，`stateNote` 要给原因；
/// - 投影行里的未知字段不能被解析丢掉（raw 原样保留），否则桥加字段就炸。
library;

import 'package:dshchat/bridge/capabilities.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/team_frames.dart';
import 'package:flutter_test/flutter_test.dart';

/// 一份合法的 `agent-team` ready 应答，带未知字段与失败成员。
Map<String, dynamic> _readyTeamJson() => <String, dynamic>{
  'sessionId': 's1',
  'requestId': 'req-1',
  'projectionState': 'ready',
  'asOfSeq': 42,
  'futureTopLevelKey': '顶层未知字段应被忽略而不是抛异常',
  'agentTeam': <String, dynamic>{
    'failure': '一个成员失败了',
    'enabled': true,
    'members': <dynamic>[
      <String, dynamic>{
        'id': 'm1',
        'name': '队长',
        'role': 'lead',
        'phase': 'active',
        'futureMemberKey': '保留我',
      },
      <String, dynamic>{
        'id': 'm2',
        'name': '队员',
        'role': 'teammate',
        'phase': 'failed',
        'error': '工具超时',
      },
    ],
    'tasks': <dynamic>[
      <String, dynamic>{
        'id': 't1',
        'subject': '做 A',
        'description': '把 A 做完',
        'status': 'in_progress',
        'blockedBy': <dynamic>['t0'],
        'writeScopes': <dynamic>['src/a'],
        'ownerName': '队长',
        'ready': false,
        'futureTaskKey': 7,
      },
      <String, dynamic>{
        'id': 't2',
        'subject': '做 B',
        'description': '',
        'status': 'completed',
      },
    ],
  },
};

/// 一份合法的 `subagents` ready 应答，第二条用老夹具的 `sessionId` 键。
Map<String, dynamic> _readyCatalogJson() => <String, dynamic>{
  'sessionId': 's1',
  'projectionState': 'ready',
  'asOfSeq': 9,
  'subagentCatalog': <dynamic>[
    <String, dynamic>{
      'id': 'sub-new',
      'sessionId': 'legacy-should-lose',
      'mode': 'continuable',
      'label': '新夹具',
      'createdAt': 1700000000000,
      'futureEntryKey': true,
    },
    <String, dynamic>{'sessionId': 'sub-legacy', 'mode': 'one-shot'},
  ],
};

void main() {
  group('TeamProjectionState', () {
    test('四态 wire 往返（含中文 label）', () {
      expect(TeamProjectionState.ready.wire, 'ready');
      expect(TeamProjectionState.ready.label, '可用');
      expect(TeamProjectionState.unavailable.wire, 'unavailable');
      expect(TeamProjectionState.migrationRequired.wire, 'migration-required');
      expect(TeamProjectionState.unknown.wire, 'unknown');

      for (final state in TeamProjectionState.values) {
        expect(TeamProjectionState.fromWire(state.wire), state);
      }
    });

    test('未知值 / 非字符串回 unknown（防御口，不抛）', () {
      expect(
        TeamProjectionState.fromWire('future-state'),
        TeamProjectionState.unknown,
      );
      expect(TeamProjectionState.fromWire(null), TeamProjectionState.unknown);
      expect(TeamProjectionState.fromWire(42), TeamProjectionState.unknown);
      expect(TeamProjectionState.fromWire(''), TeamProjectionState.unknown);
    });
  });

  group('AgentTeamView ready', () {
    test('成员 / 任务 / 计数 / 未知字段全解析', () {
      final view = AgentTeamView.fromJson(_readyTeamJson());

      expect(view.sessionId, 's1');
      expect(view.requestId, 'req-1');
      expect(view.state, TeamProjectionState.ready);
      expect(view.asOfSeq, 42);
      expect(view.hasTeamPayload, isTrue);
      expect(view.isReady, isTrue);
      expect(view.isUnavailable, isFalse);
      expect(view.isMigrationRequired, isFalse);
      expect(view.stateNote, isEmpty);
      expect(view.failure, '一个成员失败了');
      // 会话级「智能体团队动作」开关随投影 enabled 透传（2026-12-18）。
      expect(view.enabled, isTrue);

      expect(view.members, hasLength(2));
      expect(view.leadCount, 1);
      expect(view.teammateCount, 1);
      expect(view.members.first.isLead, isTrue);
      expect(view.members.last.isFailed, isTrue);
      expect(view.members.last.error, '工具超时');

      expect(view.tasks, hasLength(2));
      expect(view.activeTaskCount, 1);
      expect(view.completedTaskCount, 1);
      expect(view.tasks.first.ready, isFalse);
      expect(view.tasks.first.blockedBy, <String>['t0']);
      expect(view.tasks.first.writeScopes, <String>['src/a']);
      expect(view.tasks.first.ownerName, '队长');

      // 未知字段保留在 raw 里（桥加字段不丢信息）。
      expect(view.members.first.raw['futureMemberKey'], '保留我');
      expect(view.tasks.first.raw['futureTaskKey'], 7);
    });

    test('toJson → fromJson 后字段与未知键都还在', () {
      final view = AgentTeamView.fromJson(_readyTeamJson());
      final json = view.toJson();
      expect(json['projectionState'], 'ready');
      expect(json['agentTeam'], isA<Map<String, dynamic>>());

      final back = AgentTeamView.fromJson(json);
      expect(back.sessionId, view.sessionId);
      expect(back.requestId, view.requestId);
      expect(back.state, view.state);
      expect(back.asOfSeq, view.asOfSeq);
      expect(back.hasTeamPayload, isTrue);
      expect(back.members.map((m) => m.id).toList(), <String>['m1', 'm2']);
      expect(back.tasks.map((t) => t.id).toList(), <String>['t1', 't2']);
      expect(back.members.first.raw['futureMemberKey'], '保留我');
      expect(back.enabled, isTrue);
      expect(json['agentTeam']['enabled'], isTrue);
      expect(back.toJson(), equals(json));
    });

    test('enabled 缺省 / 非 bool 一律回 false（老桥与畸形投影防御）', () {
      final base = _readyTeamJson();
      (base['agentTeam'] as Map<String, dynamic>).remove('enabled');
      expect(AgentTeamView.fromJson(base).enabled, isFalse);

      (base['agentTeam'] as Map<String, dynamic>)['enabled'] = 'true';
      expect(AgentTeamView.fromJson(base).enabled, isFalse);
    });
  });

  group('AgentTeamView 非 ready 态', () {
    test('migration-required：完全不带投影键，也不是空团队', () {
      final view = AgentTeamView.fromJson(<String, dynamic>{
        'sessionId': 's1',
        'projectionState': 'migration-required',
      });

      expect(view.state, TeamProjectionState.migrationRequired);
      expect(view.hasTeamPayload, isFalse); // 桥只回状态，不带 agentTeam
      expect(view.isReady, isFalse);
      expect(view.isMigrationRequired, isTrue);
      expect(view.isUnavailable, isFalse);
      expect(view.members, isEmpty);
      expect(view.tasks, isEmpty);
      // 空表 ≠ 空团队：只能看 isReady。
      expect(view.hasTeam, isFalse);
      expect(view.stateNote, '会话投影需要迁移，升级内核后重试');

      final json = view.toJson();
      expect(json.containsKey('agentTeam'), isFalse);
      expect(json['projectionState'], 'migration-required');
      expect(AgentTeamView.fromJson(json).toJson(), equals(json));
    });

    test('unavailable：键在但值为 null，不能当空团队', () {
      final view = AgentTeamView.fromJson(<String, dynamic>{
        'sessionId': 's1',
        'projectionState': 'unavailable',
        'agentTeam': null,
      });

      expect(view.state, TeamProjectionState.unavailable);
      expect(view.hasTeamPayload, isFalse);
      expect(view.isReady, isFalse);
      expect(view.isMigrationRequired, isFalse);
      expect(view.isUnavailable, isTrue);
      expect(view.members, isEmpty);
      expect(view.stateNote, '这个会话还没有可用的团队投影');

      final json = view.toJson();
      expect(json.containsKey('agentTeam'), isTrue);
      expect(json['agentTeam'], isNull);
      expect(AgentTeamView.fromJson(json).toJson(), equals(json));
    });

    test('ready 但正文缺席（畸形应答）：按不可用提示', () {
      final view = AgentTeamView.fromJson(<String, dynamic>{
        'sessionId': 's1',
        'projectionState': 'ready',
      });

      expect(view.state, TeamProjectionState.ready);
      expect(view.hasTeamPayload, isFalse);
      expect(view.isReady, isFalse);
      expect(view.isUnavailable, isTrue);
      expect(view.stateNote, '会话投影暂时不可用，请稍后重试');
      expect(view.toJson().containsKey('agentTeam'), isFalse);
    });

    test('未知 projectionState：unknown，给升级提示', () {
      final view = AgentTeamView.fromJson(<String, dynamic>{
        'sessionId': 's1',
        'projectionState': 'future-state',
      });

      expect(view.state, TeamProjectionState.unknown);
      expect(view.isReady, isFalse);
      expect(view.isMigrationRequired, isFalse);
      expect(view.isUnavailable, isTrue);
      expect(view.stateNote, '团队投影状态未知，请升级桥或内核');
    });
  });

  group('AgentTeamMember', () {
    test('构造 → toJson → fromJson 字段相等', () {
      const member = AgentTeamMember(
        id: 'm1',
        name: '队长',
        role: 'lead',
        phase: 'active',
      );
      final back = AgentTeamMember.fromJson(member.toJson());
      expect(back.id, member.id);
      expect(back.name, member.name);
      expect(back.role, member.role);
      expect(back.phase, member.phase);
      expect(back.error, isNull);
    });

    test('缺省 name 退回 id，role / phase 有默认值', () {
      final member = AgentTeamMember.fromJson(<String, dynamic>{'id': 'm9'});
      expect(member.name, 'm9');
      expect(member.role, 'teammate');
      expect(member.phase, 'active');
      expect(member.error, isNull);
      expect(member.isLead, isFalse);
      expect(member.isFailed, isFalse);
    });

    test('未知字段经 raw 保留，往返不丢', () {
      final member = AgentTeamMember.fromJson(<String, dynamic>{
        'id': 'm1',
        'name': '队长',
        'role': 'lead',
        'phase': 'active',
        'futureKey': '保留我',
        'error': '',
      });
      expect(member.error, isNull); // 空串归一成 null
      final json = member.toJson();
      expect(json['futureKey'], '保留我');
      expect(AgentTeamMember.fromJson(json).toJson(), equals(json));
    });
  });

  group('AgentTeamTask', () {
    test('构造 → toJson → fromJson 字段相等', () {
      const task = AgentTeamTask(
        id: 't1',
        subject: '做 A',
        description: '把 A 做完',
        status: 'in_progress',
        blockedBy: <String>['t0'],
        writeScopes: <String>['src/a'],
        ownerName: '队长',
        ready: false,
      );
      final back = AgentTeamTask.fromJson(task.toJson());
      expect(back.id, task.id);
      expect(back.subject, task.subject);
      expect(back.description, task.description);
      expect(back.status, task.status);
      expect(back.blockedBy, task.blockedBy);
      expect(back.writeScopes, task.writeScopes);
      expect(back.ownerName, task.ownerName);
      expect(back.ready, isFalse);
      expect(back.isCompleted, isFalse);
      expect(back.isActive, isTrue);
    });

    test('缺省 status=pending / ready=true，非 bool 的 ready 不生效', () {
      final task = AgentTeamTask.fromJson(<String, dynamic>{
        'id': 't1',
        'subject': 'x',
        'description': '',
        'ready': 'yes',
      });
      expect(task.status, 'pending');
      expect(task.ready, isTrue);
      expect(task.ownerName, isNull);
      expect(task.blockedBy, isEmpty);
      expect(task.writeScopes, isEmpty);
    });

    test('未知字段经 raw 保留，往返不丢', () {
      final task = AgentTeamTask.fromJson(<String, dynamic>{
        'id': 't1',
        'subject': 'x',
        'description': '',
        'futureKey': 7,
      });
      final json = task.toJson();
      expect(json['futureKey'], 7);
      expect(AgentTeamTask.fromJson(json).toJson(), equals(json));
    });
  });

  group('SubagentCatalogEntry', () {
    test('id 优先，兼容老夹具的 sessionId 键', () {
      final withId = SubagentCatalogEntry.fromJson(<String, dynamic>{
        'id': 'sub-new',
        'sessionId': 'legacy-should-lose',
      });
      expect(withId.id, 'sub-new');

      final legacy = SubagentCatalogEntry.fromJson(<String, dynamic>{
        'sessionId': 'sub-legacy',
      });
      expect(legacy.id, 'sub-legacy');
      expect(legacy.mode, isNull);
      expect(legacy.label, isNull);
      expect(legacy.createdAt, isNull);
    });

    test('构造 → toJson → fromJson 字段相等', () {
      const entry = SubagentCatalogEntry(
        id: 'sub-1',
        mode: 'continuable',
        label: '子会话',
        createdAt: 1700000000000,
      );
      final back = SubagentCatalogEntry.fromJson(entry.toJson());
      expect(back.id, entry.id);
      expect(back.mode, entry.mode);
      expect(back.label, entry.label);
      expect(back.createdAt, entry.createdAt);
    });

    test('未知字段经 raw 保留，老 sessionId 键也不丢', () {
      final entry = SubagentCatalogEntry.fromJson(<String, dynamic>{
        'sessionId': 'sub-legacy',
        'futureKey': true,
      });
      final json = entry.toJson();
      expect(json['id'], 'sub-legacy');
      expect(json['sessionId'], 'sub-legacy');
      expect(json['futureKey'], isTrue);
      expect(SubagentCatalogEntry.fromJson(json).toJson(), equals(json));
    });
  });

  group('SubagentCatalogView', () {
    test('ready：entry 顺序与未知字段往返', () {
      final view = SubagentCatalogView.fromJson(_readyCatalogJson());
      expect(view.sessionId, 's1');
      expect(view.state, TeamProjectionState.ready);
      expect(view.asOfSeq, 9);
      expect(view.hasCatalogPayload, isTrue);
      expect(view.isReady, isTrue);
      expect(view.isUnavailable, isFalse);
      expect(view.stateNote, isEmpty);
      expect(view.entries.map((e) => e.id).toList(), <String>[
        'sub-new',
        'sub-legacy',
      ]);
      expect(view.entries.first.raw['futureEntryKey'], isTrue);

      final json = view.toJson();
      expect(json['subagentCatalog'], isA<List<dynamic>>());
      final back = SubagentCatalogView.fromJson(json);
      expect(back.entries.map((e) => e.id).toList(), <String>[
        'sub-new',
        'sub-legacy',
      ]);
      expect(back.toJson(), equals(json));
    });

    test('migration-required：不带 subagentCatalog 键', () {
      final view = SubagentCatalogView.fromJson(<String, dynamic>{
        'sessionId': 's1',
        'projectionState': 'migration-required',
      });
      expect(view.hasCatalogPayload, isFalse);
      expect(view.isReady, isFalse);
      expect(view.isMigrationRequired, isTrue);
      expect(view.isUnavailable, isFalse);
      expect(view.entries, isEmpty);
      expect(view.stateNote, '会话投影需要迁移，升级内核后重试');
      expect(view.toJson().containsKey('subagentCatalog'), isFalse);
    });

    test('unavailable：键在但值为 null', () {
      final view = SubagentCatalogView.fromJson(<String, dynamic>{
        'sessionId': 's1',
        'projectionState': 'unavailable',
        'subagentCatalog': null,
      });
      expect(view.hasCatalogPayload, isFalse);
      expect(view.isReady, isFalse);
      expect(view.isUnavailable, isTrue);
      expect(view.stateNote, '这个会话还没有可用的团队投影');
      expect(view.toJson().containsKey('subagentCatalog'), isTrue);
      expect(view.toJson()['subagentCatalog'], isNull);
    });

    test('ready 但目录缺席（畸形应答）：按不可用提示', () {
      final view = SubagentCatalogView.fromJson(<String, dynamic>{
        'sessionId': 's1',
        'projectionState': 'ready',
      });
      expect(view.isReady, isFalse);
      expect(view.isUnavailable, isTrue);
      expect(view.stateNote, '会话投影暂时不可用，请稍后重试');
    });
  });

  group('teamFrameError 中文映射', () {
    test('协议错误码翻成中文且保留 code', () {
      final missing = teamFrameError(RequestException('MISSING_PARAMS', 'x'));
      expect(missing.code, 'MISSING_PARAMS');
      expect(missing.message, '缺少会话 id，无法读取团队投影');

      final bad = teamFrameError(RequestException('BAD_PROJECTION', 'x'));
      expect(bad.message, '团队投影数据格式不正确，请升级内核或桥后重试');

      final unsupported = teamFrameError(
        RequestException('NOT_SUPPORTED', 'x'),
      );
      expect(unsupported.message, '当前桥不支持团队投影帧');
    });

    test('未知错误码保留原 message；空 message 回带 code 的兜底', () {
      expect(
        teamFrameError(RequestException('WEIRD', '桥说：出错了')).message,
        '桥说：出错了',
      );
      expect(
        teamFrameError(RequestException('WEIRD', '')).message,
        contains('WEIRD'),
      );
    });
  });

  group('supportsTeamMode 能力门控', () {
    GatewayClient gwWith({
      required List<String> capabilities,
      required List<String> frames,
    }) =>
        GatewayClient(baseUrl: 'http://127.0.0.1:1')
          ..capabilities = capabilities
          ..supportedFrames = frames;

    test('能力位 + 帧都在才为真', () {
      expect(
        gwWith(
          capabilities: <String>[DsCapabilities.teamMode],
          frames: <String>[teamModeSetFrame],
        ).supportsTeamMode,
        isTrue,
      );
    });

    test('缺能力位（内核没装 agentTeams）→ false，即使帧在词表里', () {
      expect(
        gwWith(
          capabilities: const <String>[],
          frames: <String>[teamModeSetFrame],
        ).supportsTeamMode,
        isFalse,
      );
    });

    test('缺帧的老桥 → false，即使能力位在', () {
      expect(
        gwWith(
          capabilities: <String>[DsCapabilities.teamMode],
          frames: const <String>[],
        ).supportsTeamMode,
        isFalse,
      );
    });
  });
}
