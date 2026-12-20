/// 比扬云 REST 控制面：登录 → acquire → 节点列表 → 延迟择优。
///
/// 三个端点（base 可配置，默认 `https://api1.beyondnetwork.cn`）：
/// - `POST /api/v1/tunnel/smartwan/user/login`，密码 SHA-512 小写 hex；
/// - `GET  /api/v1/tunnel/smartwan/network/acquire`，头 `Authorization: <裸token>`；
/// - `GET  /api/v2/tunnel/smartwan/network`，返回节点列表。
///
/// 节点延迟择优是**自研增强**：官方源码拿到节点列表后并不排序，直接取用；
/// 这里对每个节点做 3 秒 TCP connect 计时，选延迟最低的，失败节点排最后。
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../dlog.dart';
import 'beyond_frames.dart';

/// 默认控制面地址。
const String kBeyondDefaultBaseUrl = 'https://api1.beyondnetwork.cn';

/// acquire 返回的虚拟网络参数。
class BeyondNetwork {
  const BeyondNetwork({
    required this.ip,
    required this.mask,
    required this.gateway,
    required this.routes,
    required this.dns,
    required this.clusterId,
    required this.mtu,
  });

  final String ip;
  final String mask;
  final String gateway;
  final List<String> routes;
  final List<String> dns;
  final int clusterId;
  final int mtu;

  factory BeyondNetwork.fromJson(Map<String, dynamic> json) {
    return BeyondNetwork(
      ip: _str(json, 'ip'),
      mask: _str(json, 'mask'),
      gateway: _str(json, 'gateway'),
      routes: _strList(json['routes']),
      dns: _strList(json['dns']),
      clusterId: _int(json, 'cluster_id'),
      mtu: _int(json, 'mtu'),
    );
  }

  Map<String, dynamic> toJson() => {
        'ip': ip,
        // 原生 Android 旧版只读 networkIp（鸿蒙两键都认）。双键都发，
        // 避免跨端字段漂移导致 start 报 bad_args →「虚拟网卡启动失败」。
        'networkIp': ip,
        'mask': mask,
        'gateway': gateway,
        'routes': routes,
        'dns': dns,
        'cluster_id': clusterId,
        'mtu': mtu,
      };
}

/// 一个可用的比扬云节点（各节点的 cipher/host/port/name 可能不同）。
class BeyondNode {
  const BeyondNode({
    required this.name,
    required this.host,
    required this.cipher,
    required this.port,
  });

  final String name;
  final String host;
  final String cipher;
  final int port;

  factory BeyondNode.fromJson(Map<String, dynamic> json) {
    return BeyondNode(
      name: _str(json, 'name', keys: const ['name', 'node_name', 'title']),
      host: _str(json, 'host', keys: const ['host', 'ip', 'address', 'server']),
      cipher: _str(json, 'cipher', keys: const ['cipher', 'key', 'password']),
      port: _int(json, 'port', keys: const ['port', 'tcp_port']),
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'host': host,
        'cipher': cipher,
        'port': port,
      };
}

/// 用户输入的控制面凭证。
class BeyondCredentials {
  const BeyondCredentials({
    required this.baseUrl,
    required this.email,
    required this.password,
  });

  final String baseUrl;
  final String email;
  final String password;
}

/// 会话建立所需的全部参数（控制面流程的产物）。
class BeyondSessionParams {
  const BeyondSessionParams({
    required this.token,
    required this.cipher,
    required this.networkIp,
    required this.clusterId,
    required this.host,
    required this.port,
    required this.network,
  });

  final String token;
  final String cipher;
  final String networkIp;
  final int clusterId;
  final String host;
  final int port;
  final BeyondNetwork network;

  factory BeyondSessionParams.fromJson(Map<String, dynamic> json) {
    final rawNetwork = json['network'];
    final network = rawNetwork is Map
        ? BeyondNetwork.fromJson(_asStringMap(rawNetwork))
        : BeyondNetwork(
            ip: _str(json, 'networkIp'),
            mask: '',
            gateway: '',
            routes: const [],
            dns: const [],
            clusterId: _int(json, 'clusterId'),
            mtu: 0,
          );
    return BeyondSessionParams(
      token: _str(json, 'token'),
      cipher: _str(json, 'cipher'),
      networkIp: _str(json, 'networkIp', fallback: network.ip),
      clusterId: _int(json, 'clusterId', fallback: network.clusterId),
      host: _str(json, 'host'),
      port: _int(json, 'port'),
      network: network,
    );
  }

  Map<String, dynamic> toJson() => {
        'token': token,
        'cipher': cipher,
        'networkIp': networkIp,
        'clusterId': clusterId,
        'host': host,
        'port': port,
        'network': network.toJson(),
      };
}

// ---------------------------------------------------------------------------
// JSON 取值helpers（字段名在官方各版本间漂移，全部容忍）
// ---------------------------------------------------------------------------

Map<String, dynamic> _asStringMap(Object? value) {
  if (value is! Map) return <String, dynamic>{};
  return {
    for (final entry in value.entries) entry.key.toString(): entry.value,
  };
}

String _str(
  Map<String, dynamic> json,
  String key, {
  List<String>? keys,
  String fallback = '',
}) {
  for (final candidate in keys ?? <String>[key]) {
    final value = json[candidate];
    if (value is String && value.isNotEmpty) return value;
    if (value is num) return value.toString();
  }
  return fallback;
}

int _int(
  Map<String, dynamic> json,
  String key, {
  List<String>? keys,
  int fallback = 0,
}) {
  for (final candidate in keys ?? <String>[key]) {
    final value = json[candidate];
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) {
      final parsed = int.tryParse(value.trim());
      if (parsed != null) return parsed;
    }
  }
  return fallback;
}

List<String> _strList(Object? value) {
  if (value == null) return const <String>[];
  if (value is List) {
    return [
      for (final item in value)
        if (item != null) item.toString(),
    ];
  }
  if (value is String) {
    return value
        .split(RegExp(r'[\s,;]+'))
        .where((part) => part.isNotEmpty)
        .toList();
  }
  return const <String>[];
}

/// 从任意嵌套结构里找 token：兼容 `data.token`、`data.access_token` 以及
/// 「整个值是一段 JSON 字符串」的情况（官方某些版本把结果二次序列化）。
String? beyondExtractToken(Object? value, {int depth = 0}) {
  if (depth > 8) return null;
  if (value is String) {
    final text = value.trim();
    if (text.isEmpty) return null;
    if (text.startsWith('{') || text.startsWith('[')) {
      try {
        return beyondExtractToken(jsonDecode(text), depth: depth + 1);
      } on FormatException {
        return null;
      }
    }
    return null;
  }
  if (value is Map) {
    for (final key in const <String>[
      'token',
      'access_token',
      'accessToken',
      'AccessToken',
      'jwt',
      'auth',
      'authorization',
    ]) {
      final found = value[key];
      if (found is String && found.trim().isNotEmpty) return found.trim();
      if (found is Map || found is List) {
        final nested = beyondExtractToken(found, depth: depth + 1);
        if (nested != null) return nested;
      }
    }
    for (final item in value.values) {
      final nested = beyondExtractToken(item, depth: depth + 1);
      if (nested != null) return nested;
    }
  }
  if (value is List) {
    for (final item in value) {
      final nested = beyondExtractToken(item, depth: depth + 1);
      if (nested != null) return nested;
    }
  }
  return null;
}

// ---------------------------------------------------------------------------
// 控制面流程
// ---------------------------------------------------------------------------

String _base(String baseUrl) {
  final trimmed = baseUrl.trim();
  return trimmed.isEmpty ? kBeyondDefaultBaseUrl : trimmed.replaceAll(RegExp(r'/+$'), '');
}

Future<Map<String, dynamic>> _decodeBody(http.Response response) async {
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw StateError(
      '比扬云服务返回 ${response.statusCode}: ${response.body}',
    );
  }
  final decoded = jsonDecode(utf8.decode(response.bodyBytes));
  final map = _asStringMap(decoded);
  final data = map['data'];
  if (data is Map) return _asStringMap(data);
  return map;
}

Future<String> _login(http.Client client, BeyondCredentials c) async {
  final passwordHex = utf8.decode(beyondSha512Hex(c.password));
  final response = await client
      .post(
        Uri.parse('${_base(c.baseUrl)}/api/v1/tunnel/smartwan/user/login'),
        headers: <String, String>{'content-type': 'application/json'},
        body: jsonEncode(<String, String>{
          'email': c.email,
          'password': passwordHex,
        }),
      )
      .timeout(const Duration(seconds: 15));
  final body = await _decodeBody(response);
  final token = beyondExtractToken(body) ?? beyondExtractToken(jsonEncode(body));
  if (token == null || token.isEmpty) {
    throw StateError('比扬云登录响应里没有 token');
  }
  return token;
}

Future<BeyondNetwork> _acquire(
  http.Client client,
  BeyondCredentials c,
  String token,
) async {
  final response = await client
      .get(
        Uri.parse(
          '${_base(c.baseUrl)}/api/v1/tunnel/smartwan/network/acquire',
        ),
        headers: <String, String>{'Authorization': token},
      )
      .timeout(const Duration(seconds: 15));
  return BeyondNetwork.fromJson(await _decodeBody(response));
}

/// 从任意形状的响应里递归提取节点列表。
///
/// 真机 2026-12-20「没有返回可用节点」根因之一：v2 响应带 `ApiResult` 包装
/// （`{"code":0,"data":{"nodes":[...]}}`），旧 `_parseNodes` 只看顶层、`data`
/// 是 Map 时直接跳过 → 空。这里递归下钻 `data/nodes/direct/list/results/items`，
/// 兼容裸 List、字符串化 JSON、单节点对象、`direct` 字段（NodeListResult.getDirect）。
/// 公开供测试直接喂各版本响应样例。
List<BeyondNode> beyondParseNodes(Object? decoded, {int depth = 0}) {
  if (depth > 6) return const <BeyondNode>[];

  // 1) 裸列表 / 字符串化列表。
  if (decoded is List) {
    return [
      for (final item in decoded)
        if (item is Map) BeyondNode.fromJson(_asStringMap(item)),
    ];
  }
  if (decoded is String) {
    final t = decoded.trim();
    if (t.startsWith('[') || t.startsWith('{')) {
      try {
        return beyondParseNodes(jsonDecode(t), depth: depth + 1);
      } on FormatException {
        return const <BeyondNode>[];
      }
    }
    return const <BeyondNode>[];
  }
  if (decoded is! Map) return const <BeyondNode>[];

  final map = _asStringMap(decoded);

  // 2) 本身就是一个节点（单节点对象，如 v1 /nodes 的响应）。
  //    必须同时有 host(ip) 与 port 才认，避免把网络配置对象误当节点。
  final host = _str(map, 'host', keys: const ['host', 'ip', 'address', 'server']);
  final port = _int(map, 'port', keys: const ['port', 'tcp_port']);
  if (host.isNotEmpty && port > 0) {
    return [BeyondNode.fromJson(map)];
  }

  // 3) 容器：按下钻键递归。data 是 Map 或数组都覆盖。
  for (final key in const <String>[
    'nodes',
    'direct',
    'list',
    'results',
    'data',
    'items',
    'networks',
  ]) {
    final value = map[key];
    if (value == null) continue;
    final found = beyondParseNodes(value, depth: depth + 1);
    if (found.isNotEmpty) return found;
  }
  return const <BeyondNode>[];
}

/// 节点列表端点顺序：v2 全量优先，v1 备选兜底。
///
/// 2026-12-20 二次真机日志定案：v1 `/api/v1/tunnel/smartwan/network/nodes`
/// 只返回 4 个**同一 IP** `43.242.74.145:51820` 的备选节点；官方 `getNodeList`
/// 走 v2 `/api/v2/tunnel/smartwan/network`（**结尾必须有 `/`，否则 301**），
/// 才是完整列表——电脑桥所在的 VIP西南 `8.156.75.62:31820` 只在 v2 里。
/// 网关节点跨节点隔离（研究包 `docs/链路不通分析.md`），用 v1 的备选节点
/// 建 TUN 后 `100.64.250.1:3090` 必然探活超时，桥只能退回 IPv6/隧道。
/// 诊断日志只记状态码与响应体前 500 字，不含 token/密码（token 在请求头，不进 body）。
const List<String> kBeyondNodeEndpoints = <String>[
  '/api/v2/tunnel/smartwan/network/',
  '/api/v1/tunnel/smartwan/network/nodes',
];

/// 拉取节点列表（v2 全量优先，v1 兜底）。
Future<List<BeyondNode>> _fetchNodes(
  http.Client client,
  BeyondCredentials c,
  String token,
) async {
  String? lastError;
  for (final path in kBeyondNodeEndpoints) {
    final url = '${_base(c.baseUrl)}$path';
    http.Response response;
    try {
      response = await client
          .get(Uri.parse(url), headers: <String, String>{'Authorization': token})
          .timeout(const Duration(seconds: 15));
    } on Object catch (e) {
      lastError = '$path 请求失败: $e';
      DshLog.w('beyond nodes $lastError');
      continue;
    }
    final preview = _responsePreview(response);
    DshLog.w('beyond nodes $path -> ${response.statusCode} $preview');
    if (response.statusCode < 200 || response.statusCode >= 300) {
      lastError = '$path 返回 ${response.statusCode}';
      continue;
    }
    List<BeyondNode> nodes;
    try {
      nodes = beyondParseNodes(jsonDecode(utf8.decode(response.bodyBytes)));
    } on Object catch (e) {
      lastError = '$path 解析失败: $e';
      DshLog.w('beyond nodes $lastError');
      continue;
    }
    if (nodes.isEmpty) {
      lastError = '$path 解析到 0 个节点';
      continue;
    }
    DshLog.w('beyond nodes $path 解析到 ${nodes.length} 个节点，选延迟最优');
    return nodes;
  }
  throw StateError('比扬云没有返回可用节点（$lastError）');
}

/// 响应体前 500 字的可读预览（仅诊断用）。
String _responsePreview(http.Response response) {
  try {
    final body = utf8.decode(response.bodyBytes);
    return body.length > 500 ? '${body.substring(0, 500)}…' : body;
  } on Object {
    return '<非 UTF-8 响应体>';
  }
}

/// 延迟择优：对每个节点做 3 秒 TCP connect 计时，选延迟最低的。
///
/// 官方源码不排序（按列表顺序取），这是自研增强；全部连接失败时退回第一个，
/// 让上层仍有一次真实连接机会，而不是直接判定无节点。
Future<BeyondNode> beyondSelectFastestNode(
  List<BeyondNode> nodes, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  if (nodes.isEmpty) throw StateError('比扬云没有可用节点');
  var best = nodes.first;
  var bestLatency = const Duration(days: 1);
  for (final node in nodes) {
    final stopwatch = Stopwatch()..start();
    Socket? socket;
    try {
      socket = await Socket.connect(node.host, node.port, timeout: timeout);
      stopwatch.stop();
      if (stopwatch.elapsed < bestLatency) {
        bestLatency = stopwatch.elapsed;
        best = node;
      }
    } on Object {
      stopwatch.stop();
    } finally {
      socket?.destroy();
    }
  }
  return best;
}

/// 完整控制面流程：login → acquire → nodes → 选节点。
Future<BeyondSessionParams> beyondAuthenticate(
  BeyondCredentials c, {
  http.Client? client,
}) async {
  final owned = client == null;
  final httpClient = client ?? http.Client();
  try {
    final token = await _login(httpClient, c);
    final network = await _acquire(httpClient, c, token);
    final nodes = await _fetchNodes(httpClient, c, token);
    final node = await beyondSelectFastestNode(nodes);
    return BeyondSessionParams(
      token: token,
      cipher: node.cipher,
      networkIp: network.ip,
      clusterId: network.clusterId,
      host: node.host,
      port: node.port,
      network: network,
    );
  } finally {
    if (owned) httpClient.close();
  }
}
