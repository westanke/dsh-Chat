/// 设置页「能力位」开关的回归用例（2026-12-22）。
///
/// 三条口径：全量展示 60 位 / 必要功能不可关 / 用户关掉后门控判否。
library;

import 'package:dshchat/bridge/capabilities.dart';
import 'package:dshchat/bridge/capability_gate.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';

GatewayClient _gwWith(
  List<String> caps, {
  List<String> frames = const ['commands'],
}) =>
    GatewayClient(baseUrl: 'http://127.0.0.1:1')
      ..capabilities = caps
      ..supportedFrames = frames;

void main() {
  test('kCapabilityMetas 全量 60 位、无重复、含 22 个已登记位', () {
    expect(kCapabilityMetas, hasLength(60));
    final bits = kCapabilityMetas.map((m) => m.bit).toList();
    expect(bits.toSet(), hasLength(60), reason: '同一能力位不许展示两次');
    expect(bits.toSet(), containsAll(kFrameAlreadyUsedCapabilities.toSet()));
    expect(
      kCapabilityMetas.where((m) => m.essential).map((m) => m.bit).toSet(),
      {
        DsCapabilities.sessionList,
        DsCapabilities.history,
        DsCapabilities.sessionRead,
        DsCapabilities.devicePairing,
      },
      reason: '必要功能仅核心链路四位，其余全部可由用户开关',
    );
    for (final m in kCapabilityMetas) {
      expect(m.labelKey, isNotEmpty, reason: m.bit);
    }
  });

  test('默认全开：新实例未设置时每位都启用', () {
    final s = AppSettings();
    for (final m in kCapabilityMetas) {
      expect(s.capabilityEnabled(m.bit), isTrue, reason: m.bit);
    }
  });

  test('非必要位可关可开，必要位不可关', () {
    final s = AppSettings();
    s.setCapabilityEnabled(DsCapabilities.commands, false);
    expect(s.capabilityEnabled(DsCapabilities.commands), isFalse);
    s.setCapabilityEnabled(DsCapabilities.commands, true);
    expect(s.capabilityEnabled(DsCapabilities.commands), isTrue);

    for (final bit in <String>[
      DsCapabilities.sessionList,
      DsCapabilities.history,
      DsCapabilities.sessionRead,
      DsCapabilities.devicePairing,
    ]) {
      s.setCapabilityEnabled(bit, false);
      expect(s.capabilityEnabled(bit), isTrue, reason: bit);
    }
  });

  test('CapabilityGate 读用户开关：关掉后即使服务端有能力也判否', () {
    const bit = DsCapabilities.commands;
    final gw = _gwWith([bit]);
    final before = appSettings.capabilityEnabled(bit);
    addTearDown(() => appSettings.setCapabilityEnabled(bit, before));

    expect(CapabilityGate.enabled(gw, bit), isTrue);
    appSettings.setCapabilityEnabled(bit, false);
    expect(CapabilityGate.enabled(gw, bit), isFalse);
    appSettings.setCapabilityEnabled(bit, true);
    expect(CapabilityGate.enabled(gw, bit), isTrue);
  });
}
