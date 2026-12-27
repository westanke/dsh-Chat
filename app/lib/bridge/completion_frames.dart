/// 补齐矩阵 ②–⑦ 的客户端协议层（LOCAL-02..07）。
///
/// 事实来源：dsh-remote-bridge `src/host/ws-completion.ts`、
/// `src/host/bridge/kernel-allowlist.ts`、`docs/api/asyncapi.yaml`。
/// 能力与帧一一对应，老桥缺位时 UI 用 `CapabilityGate` 隐藏入口，
/// 不给用户呈现「点了才报 NOT_IMPLEMENTED」的假按钮。
library;

import '../design/l10n.dart';
import 'gateway.dart';

/// 候选线路条目（② 端口自动迁移后按实际端口上报）。
class RelayRoute {
  const RelayRoute({required this.url, required this.name, required this.transport});

  factory RelayRoute.fromJson(Map<String, dynamic> j) => RelayRoute(
        url: (j['url'] ?? '') as String,
        name: (j['name'] ?? '') as String,
        transport: (j['transport'] ?? 'http') as String,
      );

  final String url;
  final String name;
  final String transport;
}

/// 补齐矩阵 ②–⑦ 的帧族（extension on [GatewayClient]）。
extension CompletionFrames on GatewayClient {
  /// ② 候选线路数据化：老桥没有该帧时返回空列表，由调用方沿用旧地址表。
  Future<List<RelayRoute>> relayRoutes() async {
    final reply = await request('relay-routes', const <String, dynamic>{});
    final raw = reply['routes'];
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map) RelayRoute.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  /// ③ 中继只读诊断（桥不开放远端写，仅取状态）。
  Future<Map<String, dynamic>> relayReadOnly(String verb) async {
    const allowed = <String>{'relay-config', 'relay-diagnostics'};
    if (!allowed.contains(verb)) throw ArgumentError('Unsupported relay verb: $verb');
    return request(verb, const <String, dynamic>{});
  }

  /// ④ 过程详情 / 停止交代 / 来源指针（只读，先经会话可见性校验）。
  Future<Map<String, dynamic>> processDetail(String verb, String sessionId, {int? limit, int? skip}) async {
    const allowed = <String>{
      'session-step', 'session-changes', 'turn-steps', 'stop-summary', 'run-timeline', 'answer-sources',
    };
    if (!allowed.contains(verb)) throw ArgumentError('Unsupported process verb: $verb');
    if (sessionId.isEmpty) throw ArgumentError(L10n.tr('bridge-core.s254'));
    return request(verb, <String, dynamic>{
      'sessionId': sessionId,
      'limit': ?limit,
      'skip': ?skip,
    });
  }

  /// ⑤ 技能目录与操作卡封闭动词。
  Future<Map<String, dynamic>> skillFrame(String verb, Map<String, dynamic> payload) async {
    const allowed = <String>{
      'skills', 'skill-content', 'skill-create', 'skill-save', 'skill-delete',
      'skill-trash', 'skill-trash-restore', 'action-card-act',
    };
    if (!allowed.contains(verb)) throw ArgumentError('Unsupported skill verb: $verb');
    return request(verb, payload);
  }

  /// ⑥ 子代理续话 / 打断与 @ 引用发现（走内核白名单）。
  Future<Map<String, dynamic>> subagentPrompt(Map<String, dynamic> requestBody) =>
      request('subagent-prompt', <String, dynamic>{'request': requestBody});

  Future<Map<String, dynamic>> subagentInterrupt(String childSessionId) async {
    if (childSessionId.isEmpty) throw ArgumentError(L10n.tr('bridge-core.s254'));
    return request('subagent-interrupt', <String, dynamic>{'childSessionId': childSessionId});
  }

  Future<Map<String, dynamic>> references(String sessionId, String query) async {
    if (sessionId.isEmpty) throw ArgumentError(L10n.tr('bridge-core.s254'));
    return request('references', <String, dynamic>{'sessionId': sessionId, 'query': query});
  }

  /// ⑦ 渠道与账号只读投影。
  Future<Map<String, dynamic>> channelsReadOnly(String verb) async {
    const allowed = <String>{'channels', 'channel-discover', 'deepseek-account', 'credentials-describe'};
    if (!allowed.contains(verb)) throw ArgumentError('Unsupported channel verb: $verb');
    return request(verb, const <String, dynamic>{});
  }
}
