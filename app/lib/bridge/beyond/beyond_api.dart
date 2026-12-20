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

List<BeyondNode> _parseNodes(Object? decoded) {
  final map = _asStringMap(decoded);
  for (final key in const <String>['nodes', 'list', 'data', 'results']) {
    final value = map[key];
    if (value is List) {
      return [
        for (final item in value)
          if (item is Map) BeyondNode.fromJson(_asStringMap(item)),
      ];
    }
    if (value is String && value.trim().startsWith('[')) {
      try {
        return _parseNodes(jsonDecode(value));
      } on FormatException {
        continue;
      }
    }
  }
  if (decoded is List) {
    return [
      for (final item in decoded)
        if (item is Map) BeyondNode.fromJson(_asStringMap(item)),
    ];
  }
  return const <BeyondNode>[];
}

Future<List<BeyondNode>> _fetchNodes(
  http.Client client,
  BeyondCredentials c,
  String token,
) async {
  final response = await client
      .get(
        Uri.parse('${_base(c.baseUrl)}/api/v2/tunnel/smartwan/network'),
        headers: <String, String>{'Authorization': token},
      )
      .timeout(const Duration(seconds: 15));
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw StateError('比扬云节点列表返回 ${response.statusCode}');
  }
  final nodes = _parseNodes(jsonDecode(utf8.decode(response.bodyBytes)));
  if (nodes.isEmpty) throw StateError('比扬云没有返回可用节点');
  return nodes;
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
