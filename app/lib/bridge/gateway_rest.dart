/// GatewayClient 的 REST 兜底通道（真机反馈 2026-11-04 第 7 项）。
/// 拆出原因：宪法 §7 单文件 ≤500 行（gateway.dart 已超线）。
///
/// 3.0 起工作区创建已改走 `workspace-create` 帧（见 workspace_manage.dart，
/// 桥侧支持 rootId + 根内相对 path）；本文件不再含 POST /chat/workspaces。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'content.dart';
import 'device.dart';
import '../design/l10n.dart';
import 'client_brief.dart';
import 'gateway.dart';

/// REST POST /api/v1/chat/workspaces（登记工作区；chat.write scope）。
/// [path] 是已登记根内相对路径；目录必须已存在（createWorkspace lstat 校验），
/// 幂等返回既有工作区。返回 workspaceId。
/// REST PATCH /api/v1/chat/workspaces/{id}（改工作区名，chat.write scope）。
/// 内核自定的 title 不合意时用来落成「手机会话」。
Future<void> gatewayRenameWorkspace(
  GatewayClient gateway,
  String workspaceId,
  String title,
) async {
  await _restJson(
    gateway,
    method: 'PATCH',
    path: '/api/v1/chat/workspaces/${Uri.encodeComponent(workspaceId)}',
    body: {'title': title},
    fail: L10n.tr('bridge-net.s78'),
    timeout: L10n.tr('bridge-net.s79'),
    okCodes: const [200],
  );
}

/// REST JSON 请求骨架：Bearer token + 超时 + 状态码校验。
/// 返回解码后的 JSON 体（无 body/空 body 回空 Map）。
///
/// [body] 是 `Object?`：多数接口是扁平 `Map<String,String>`，大消息通道要塞
/// `content` 数组（嵌套），所以不能定死成字符串 map。[timeoutDuration] 默认
/// 30s，上传大图的那次调用给更长的时限。
Future<Object?> _restJson(
  GatewayClient gateway, {
  required String method,
  required String path,
  required Object? body,
  required String fail,
  required String timeout,
  List<int> okCodes = const [200, 201],
  Duration timeoutDuration = const Duration(seconds: 30),
}) async {
  final token = gateway.token;
  if (token == null || token.isEmpty) {
    throw RequestException('NO_TOKEN', L10n.tr('bridge-net.s12'));
  }
  final base = gateway.baseUrl.replaceAll(RegExp(r'/+$'), '');
  final uri = Uri.parse('$base$path');
  final client = http.Client();
  try {
    final request = http.Request(method, uri)
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode(body);
    final resp = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(timeoutDuration);
    if (!okCodes.contains(resp.statusCode)) {
      throw RequestException(
        'HTTP_${resp.statusCode}',
        '$fail（HTTP ${resp.statusCode}）',
      );
    }
    if (resp.body.isEmpty) return const {};
    return jsonDecode(resp.body);
  } on TimeoutException {
    throw RequestException('TIMEOUT', timeout);
  } finally {
    client.close();
  }
}

/// REST 大消息通道上限（bridge routes/chat.ts `readJson(req, 12_000_000)`）：
/// 整条消息 body 12 MB。多图叠加超过它服务端会 413，客户端先挡（见
/// gatewayRestMessageLimitHint）。
const int restMessageLimitBytes = 12000000;

/// 一次消息内容超 REST 通道上限时的提示（chat_state.send 里就地挡下）。
String gatewayRestMessageLimitHint(int bytes) {
  final mb = (bytes / (1024 * 1024)).toStringAsFixed(1);
  return L10n.tr('bridge-net.s80', {'mb': mb}) +
      L10n.tr('bridge-net.s81', {
        'limit': (restMessageLimitBytes / (1024 * 1024)).floor(),
      });
}

/// 大消息发送（3.0.0）：REST `POST /chat/sessions/{id}/messages` 退役，改走
/// `message-open` / `message-chunk` / `message-finish` 三分块帧。整份 content JSON
/// 编成 base64 按 ≤512 KB 切开，绕过 WS 单帧 1 MiB 上限；桥按 index 拼回后走
/// 与 `message` 帧同一个 chat.prompt 路径。签名不变，chat_state.dart 不用动。
Future<void> gatewaySendMessage(
  GatewayClient gateway, {
  required String sessionId,
  required List<PromptPart> parts,
  String mode = 'queue',
}) async {
  final bytes = utf8.encode(jsonEncode(parts.map((p) => p.toJson()).toList()));
  if (bytes.isEmpty || bytes.length > 12_000_000) {
    throw RequestException('PAYLOAD_TOO_LARGE', L10n.tr('bridge-net.s83'));
  }
  // 幂等键：桥按 (deviceId, clientRequestId) 去重，重试不会发两条。
  final clientRequestId =
      'c${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 32)}';
  final opened = await gateway.request('message-open', <String, dynamic>{
    'sessionId': sessionId,
    'mode': mode,
    'clientTimeZone': DshDevice.ianaZone,
    'clientRequestId': clientRequestId,
    'totalBytes': bytes.length,
    'locale': L10n.acceptLanguage,
  });
  final uploadId = opened['uploadId'];
  if (uploadId is! String || uploadId.isEmpty) {
    throw RequestException('BAD_REPLY', L10n.tr('bridge-feat.s196'));
  }
  final encoded = base64.encode(bytes);
  const chunkChars = 512 * 1024; // base64 字符数 = 字节数（ASCII）
  var index = 0;
  for (var i = 0; i < encoded.length; i += chunkChars) {
    final end = (i + chunkChars < encoded.length) ? i + chunkChars : encoded.length;
    await gateway.request('message-chunk', <String, dynamic>{
      'uploadId': uploadId,
      'index': index,
      'data': encoded.substring(i, end),
    });
    index += 1;
  }
  await gateway.request('message-finish', <String, dynamic>{
    'uploadId': uploadId,
    'clientRequestId': clientRequestId,
  });
}

/// REST GET /api/v1/roots/resolve?path=<绝对路径>（openapi.yaml:151-177，
/// resolveAbsolutePath；files.read scope）：把 deliverables 事件里的服务器
/// 绝对路径映射进已登记的工作区根。应答 ResolvedPath{rootId, path(WirePath), kind,
/// size, modifiedAt, contentType}。
///
/// 404 在响应体 `error.code` 里区分两种原因（HTTP 状态码都是 404）：
/// `PATH_NOT_FOUND` = 根内文件不存在/已移走；`PATH_OUTSIDE_ROOTS` = 不在任何
/// 已登记根内。3.0 起设备已无「授权目录」概念，不能把两者都译成授权问题。
String? bridgeRestErrorCode(String body) {
  try {
    final j = jsonDecode(body);
    if (j is! Map) return null;
    final error = j['error'];
    final code = error is Map ? error['code'] : null;
    return code is String && code.isNotEmpty ? code : null;
  } on FormatException {
    return null;
  }
}

Future<ResolvedFile> gatewayResolvePath(
  GatewayClient gateway,
  String absolutePath, {
  http.Client? client,
}) async {
  final token = gateway.token;
  if (token == null || token.isEmpty) {
    throw RequestException('NO_TOKEN', L10n.tr('bridge-net.s12'));
  }
  final base = gateway.baseUrl.replaceAll(RegExp(r'/+$'), '');
  final uri = Uri.parse(
    '$base/api/v1/roots/resolve?path=${Uri.encodeComponent(absolutePath)}',
  );
  final httpClient = client ?? http.Client();
  try {
    final resp = await httpClient
        .get(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Accept-Language': L10n.acceptLanguage,
            ...await ClientBrief.headers(),
          },
        )
        .timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) {
      if (resp.statusCode == 404) {
        final code = bridgeRestErrorCode(resp.body);
        if (code == 'PATH_NOT_FOUND') {
          throw RequestException('FILE_NOT_FOUND', L10n.tr('bridge-net.s207'));
        }
        if (code == 'PATH_OUTSIDE_ROOTS') {
          throw RequestException(
            'FILE_OUTSIDE_ROOTS',
            L10n.tr('bridge-net.s208'),
          );
        }
        throw RequestException('FILE_404', L10n.tr('bridge-net.s84'));
      }
      throw RequestException(
        'HTTP_${resp.statusCode}',
        L10n.tr('bridge-net.s85', {'status': resp.statusCode}),
      );
    }
    final j = jsonDecode(resp.body) as Map<String, dynamic>;
    final kind = j['kind'];
    if (kind != 'file') {
      throw RequestException('NOT_FILE', L10n.tr('bridge-net.s86'));
    }
    return ResolvedFile(
      rootId: (j['rootId'] ?? '') as String,
      path: (j['path'] ?? '') as String,
      size: j['size'] as int?,
      modifiedAt: (j['modifiedAt'] as num?)?.toInt(),
      contentType: j['contentType'] as String?,
    );
  } on TimeoutException {
    throw RequestException('TIMEOUT', L10n.tr('bridge-net.s87'));
  } finally {
    if (client == null) httpClient.close();
  }
}

/// resolveAbsolutePath 的应答（openapi.yaml:1820-1831，只取客户端要用的字段）。
class ResolvedFile {
  const ResolvedFile({
    required this.rootId,
    required this.path,
    this.size,
    this.modifiedAt,
    this.contentType,
  });

  final String rootId;

  /// 已登记根内相对路径（WirePath）——传回 content 端点用。
  final String path;
  final int? size;

  /// 宿主文件 mtime（毫秒）。磁盘缓存做弱 ETag 校验用，桥的
  /// `etagFromStat` 也是 size + mtime 两部分。
  final int? modifiedAt;
  final String? contentType;
}

/// REST GET /api/v1/roots（listRoots，openapi.yaml:135-149，files.read
/// scope）：已登记的工作区根清单。Root{id,label,createdAt}，绝对路径不下发。
/// @ 文件补全用：先拿根，再对各根列目录。
Future<List<GatewayRoot>> gatewayListRoots(GatewayClient gateway) async {
  final token = gateway.token;
  if (token == null || token.isEmpty) {
    throw RequestException('NO_TOKEN', L10n.tr('bridge-net.s12'));
  }
  final base = gateway.baseUrl.replaceAll(RegExp(r'/+$'), '');
  final uri = Uri.parse('$base/api/v1/roots');
  final client = http.Client();
  try {
    final resp = await client
        .get(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Accept-Language': L10n.acceptLanguage,
            ...await ClientBrief.headers(),
          },
        )
        .timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) {
      throw RequestException(
        'HTTP_${resp.statusCode}',
        L10n.tr('bridge-net.s88'),
      );
    }
    final j = jsonDecode(resp.body);
    final items = j is Map ? j['items'] : null;
    if (items is! List) return const [];
    return [
      for (final it in items)
        if (it is Map)
          GatewayRoot(
            id: (it['id'] ?? '') as String,
            label: (it['label'] ?? '') as String,
          ),
    ];
  } on TimeoutException {
    throw RequestException('TIMEOUT', L10n.tr('bridge-net.s89'));
  } finally {
    client.close();
  }
}

/// listRoots 应答项（openapi.yaml:1862-1870，只取客户端要用的字段）。
class GatewayRoot {
  const GatewayRoot({required this.id, required this.label});

  final String id;
  final String label;
}

/// REST GET /api/v1/roots/{rootId}/entries?path=`<WirePath>`
/// （listEntries，openapi.yaml:177-200，files.read scope）：懒分页目录页。
/// [wirePath] 传根内相对路径（'' = 根，path-policy.ts:55 空段合法）；返回按
/// 目录优先、名称升序排好的条目（只保留 file/directory，symlink/other 不进
/// @ 补全）。403=无权访问该目录。
Future<List<GatewayEntry>> gatewayListEntries(
  GatewayClient gateway,
  String rootId,
  String wirePath,
) async {
  final token = gateway.token;
  if (token == null || token.isEmpty) {
    throw RequestException('NO_TOKEN', L10n.tr('bridge-net.s12'));
  }
  final base = gateway.baseUrl.replaceAll(RegExp(r'/+$'), '');
  final uri = Uri.parse(
    '$base/api/v1/roots/${Uri.encodeComponent(rootId)}/entries'
    '?path=${Uri.encodeComponent(wirePath)}&limit=500',
  );
  final client = http.Client();
  try {
    final resp = await client
        .get(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Accept-Language': L10n.acceptLanguage,
            ...await ClientBrief.headers(),
          },
        )
        .timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) {
      throw RequestException(
        resp.statusCode == 403 ? 'DIR_403' : 'HTTP_${resp.statusCode}',
        resp.statusCode == 403
            ? L10n.tr('bridge-net.s90')
            : L10n.tr('bridge-net.s91'),
      );
    }
    final j = jsonDecode(resp.body);
    final entries = j is Map ? j['entries'] : null;
    if (entries is! List) return const [];
    final out = <GatewayEntry>[];
    for (final e in entries) {
      if (e is! Map) continue;
      final kind = (e['kind'] ?? '') as String;
      if (kind != 'file' && kind != 'directory') continue;
      out.add(
        GatewayEntry(
          name: (e['name'] ?? '') as String,
          path: (e['path'] ?? '') as String,
          kind: kind,
        ),
      );
    }
    out.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return out;
  } on TimeoutException {
    throw RequestException('TIMEOUT', L10n.tr('bridge-net.s92'));
  } finally {
    client.close();
  }
}

/// listEntries 应答项（FileEntry，openapi.yaml:1872-1881，裁剪字段）。
class GatewayEntry {
  const GatewayEntry({
    required this.name,
    required this.path,
    required this.kind,
  });

  final String name;
  final String path;
  final String kind;

  bool get isDirectory => kind == 'directory';
}

/// REST GET /api/v1/roots/{rootId}/content?path=`<WirePath>`
/// （openapi.yaml:243-286，readContent；files.read scope）：取文件原始字节。
Future<List<int>> gatewayReadFileBytes(
  GatewayClient gateway,
  String rootId,
  String wirePath,
) {
  return gatewayHttpBytes(
    gateway,
    '/api/v1/roots/$rootId/content?path=${Uri.encodeComponent(wirePath)}',
  );
}

/// REST GET /api/v1/chat/agent-presets（listAgentPresets，openapi.yaml:458-474，
/// chat.read scope）：Agent 预设清单（「代码工作视图」第三段用）。
Future<List<GatewayAgentPreset>> gatewayAgentPresets(
  GatewayClient gateway,
) async {
  final token = gateway.token;
  if (token == null || token.isEmpty) {
    throw RequestException('NO_TOKEN', L10n.tr('bridge-net.s12'));
  }
  final base = gateway.baseUrl.replaceAll(RegExp(r'/+$'), '');
  final uri = Uri.parse('$base/api/v1/chat/agent-presets');
  final client = http.Client();
  try {
    final resp = await client
        .get(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Accept-Language': L10n.acceptLanguage,
            ...await ClientBrief.headers(),
          },
        )
        .timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) {
      throw RequestException(
        'HTTP_${resp.statusCode}',
        L10n.tr('bridge-net.s93'),
      );
    }
    final j = jsonDecode(resp.body);
    final items = j is Map ? j['items'] : null;
    if (items is! List) return const [];
    return [
      for (final it in items)
        if (it is Map)
          GatewayAgentPreset.fromJson(Map<String, dynamic>.from(it)),
    ];
  } on TimeoutException {
    throw RequestException('TIMEOUT', L10n.tr('bridge-net.s94'));
  } finally {
    client.close();
  }
}

/// AgentPreset（openapi.yaml:2064）：required id/name/trust/isDefault/available，
/// description 可选；trust 标记预设来源（'system' 内置 / 'user' 自定义）。
class GatewayAgentPreset {
  const GatewayAgentPreset({
    required this.id,
    required this.name,
    this.description,
    required this.trust,
    required this.isDefault,
    required this.available,
  });

  final String id;
  final String name;
  final String? description;
  final String trust; // 'system' | 'user'
  final bool isDefault;
  final bool available;

  factory GatewayAgentPreset.fromJson(Map<String, dynamic> j) {
    return GatewayAgentPreset(
      id: (j['id'] ?? '') as String,
      name: (j['name'] ?? '') as String,
      description: j['description'] as String?,
      trust: (j['trust'] ?? 'system') as String,
      isDefault: j['isDefault'] == true,
      available: j['available'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (description != null) 'description': description,
    'trust': trust,
    'isDefault': isDefault,
    'available': available,
  };
}

/// REST PUT /api/v1/chat/sessions/{sessionId}/agent-preset
/// （selectSessionAgentPreset，openapi.yaml:1406-1435）：仅空白会话可切换，
/// 桥端在首条消息后锁定预设（409 = 预设已锁，UI 提示「仅空白会话可切换」）。
/// 返回桥端确认落库的 agentPreset id。
Future<String?> gatewaySelectAgentPreset(
  GatewayClient gateway,
  String sessionId,
  String presetId,
) async {
  final resp = await _restJson(
    gateway,
    method: 'PUT',
    path:
        '/api/v1/chat/sessions/${Uri.encodeComponent(sessionId)}/agent-preset',
    body: {'agentPreset': presetId},
    fail: L10n.tr('bridge-net.s95'),
    timeout: L10n.tr('bridge-net.s96'),
    okCodes: const [200],
  );
  final preset = resp is Map ? resp['agentPreset'] : null;
  return preset is String ? preset : null;
}

/// 设置命名空间 REST 兜底已随 3.0.0 退役；读走 `settings-namespaces` 帧。
///
/// REST GET /api/v1/settings/plugins（`plugin-inventory-v1`，只读）。
///
/// 这是桥最早的插件清单面（`src/host/plugin-inventory.ts`）：只回
/// 包名 / 版本 / 状态，没有 `installTarget`、`official` 这类目录信息。
/// 用在**兜底**：桥没有 `plugin-catalog` 帧时，至少让用户看到装了哪些包。
Future<Object?> gatewayPluginInventory(GatewayClient gateway) {
  return _restJson(
    gateway,
    method: 'GET',
    path: '/api/v1/settings/plugins',
    body: null,
    fail: L10n.tr('bridge-net.s203'),
    timeout: L10n.tr('bridge-net.s204'),
    okCodes: const [200],
  );
}
