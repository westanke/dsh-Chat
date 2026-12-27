/// 能力位门控的回归用例（bridge 缺口清单 §2）。
///
/// 这些用例锁三件事：
/// 1. [kCapabilityFeatures] 与 §2 的 29 位一一对应、每位恰好一次；
/// 2. [CapabilityGate.enabled] 的位 + 帧双检（位缺 = false；位在但帧没声明
///    也保守返回 false；事件型能力只看位）；
/// 3. [CapabilityGate.missing] 与 [CapabilityGate.require] 的行为与文案。
///
/// 网关用真实 [GatewayClient] 构造（构造函数不建连），直接给公开的
/// `capabilities` / `supportedFrames` 赋值，不引入测试专用假实现。
library;

import 'package:dshchat/bridge/capabilities.dart';
import 'package:dshchat/bridge/capability_gate.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:flutter_test/flutter_test.dart';

/// 造一个不建连的网关，只填门控要读的两张表。
GatewayClient _gwWith({
  required List<String> capabilities,
  List<String> frames = const [],
}) {
  return GatewayClient(baseUrl: 'http://127.0.0.1:1')
    ..capabilities = capabilities
    ..supportedFrames = frames;
}

/// 表里所有带帧能力的帧名（含共享帧 `sessions`，重复无妨——只做 contains）。
List<String> _allFrames() => <String>[
  for (final feature in kCapabilityFeatures)
    if (feature.frame != null) feature.frame!,
];

void main() {
  test('kCapabilityFeatures：29 位各出现一次，且与 §2 清单完全一致', () {
    final bits = kCapabilityFeatures.map((f) => f.bit).toList();

    expect(bits, hasLength(29));
    expect(bits.toSet(), hasLength(29), reason: '同一能力位不许在表里重复');
    expect(bits.toSet(), kFrameAlreadyUsedCapabilities.toSet());
    expect(bits, kFrameAlreadyUsedCapabilities, reason: '表顺序应与清单顺序一致');

    for (final feature in kCapabilityFeatures) {
      expect(feature.feature.trim(), isNotEmpty, reason: feature.bit);
      expect(feature.entry.trim(), isNotEmpty, reason: feature.bit);
    }
  });

  test('enabled：位缺失为 false，位 + 帧齐备为 true（29 位全覆盖）', () {
    final allBits = kFrameAlreadyUsedCapabilities.toList();
    final allFrames = _allFrames();
    final all = _gwWith(capabilities: allBits, frames: allFrames);

    for (final feature in kCapabilityFeatures) {
      expect(CapabilityGate.enabled(all, feature.bit), isTrue,
          reason: '${feature.bit} 齐备时应为 true');

      final missingBit = _gwWith(
        capabilities: allBits.where((b) => b != feature.bit).toList(),
        frames: allFrames,
      );
      expect(CapabilityGate.enabled(missingBit, feature.bit), isFalse,
          reason: '${feature.bit} 缺失时应为 false');
    }
  });

  test('enabled：位声明但对应帧未声明（含老桥空帧表）时保守判 false', () {
    final noFrames = _gwWith(capabilities: <String>[DsCapabilities.jobOutput]);
    expect(CapabilityGate.enabled(noFrames, DsCapabilities.jobOutput), isFalse,
        reason: '帧表为空 = 老桥不认 frames 字段，不能冒险发帧');

    noFrames.supportedFrames = const <String>['job-output'];
    expect(CapabilityGate.enabled(noFrames, DsCapabilities.jobOutput), isTrue);

    // 事件型能力没有 1:1 帧，只看能力位。
    final eventOnly = _gwWith(
      capabilities: <String>[DsCapabilities.turnFailure],
    );
    expect(
      CapabilityGate.enabled(eventOnly, DsCapabilities.turnFailure),
      isTrue,
    );
  });

  test('enabled：未登记的位按「只查能力位」处理', () {
    final gw = _gwWith(capabilities: <String>['future-bit-v1']);
    expect(CapabilityGate.enabled(gw, 'future-bit-v1'), isTrue);
    expect(CapabilityGate.enabled(gw, 'unknown-bit-v1'), isFalse);
  });

  test('when：支持时构造，缺位时返回 null 而不是抛错', () {
    final gw = _gwWith(
      capabilities: <String>[DsCapabilities.sessionRename],
      frames: const <String>['session-rename'],
    );

    expect(
      CapabilityGate.when(gw, DsCapabilities.sessionRename, () => 'ok'),
      'ok',
    );
    expect(
      CapabilityGate.when(gw, DsCapabilities.sessionFork, () => 'ok'),
      isNull,
    );
  });

  test('missing：恰好返回缺失子集，且保持表顺序', () {
    const present = <String>[
      DsCapabilities.sessionList,
      DsCapabilities.turnCancel,
      DsCapabilities.questions,
      DsCapabilities.history,
    ];
    final gw = _gwWith(
      capabilities: present,
      frames: const <String>['sessions', 'session-cancel', 'question-answer', 'history'],
    );

    final expected = kFrameAlreadyUsedCapabilities
        .where((bit) => !present.contains(bit))
        .toList();
    expect(CapabilityGate.missing(gw), expected);
    expect(CapabilityGate.missing(gw), hasLength(25));
  });

  test('require：不支持时抛 NOT_SUPPORTED，消息带功能名与更新提示', () async {
    final gw = _gwWith(capabilities: const <String>[]);

    await expectLater(
      CapabilityGate.require(
        gw,
        DsCapabilities.jobOutput,
        '任务输出',
        () async => 1,
      ),
      throwsA(
        isA<RequestException>()
            .having((e) => e.code, 'code', 'NOT_SUPPORTED')
            .having((e) => e.message, 'message', contains('任务输出'))
            .having((e) => e.message, 'message', contains('需要更新主机')),
      ),
    );
  });

  test('require：支持时原样执行并返回结果', () async {
    final gw = _gwWith(
      capabilities: <String>[DsCapabilities.jobOutput],
      frames: const <String>['job-output'],
    );

    final value = await CapabilityGate.require(
      gw,
      DsCapabilities.jobOutput,
      '任务输出',
      () async => 42,
    );
    expect(value, 42);
  });
}
