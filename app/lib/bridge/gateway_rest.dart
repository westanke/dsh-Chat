/// GatewayClient 的 REST 兜底通道（真机反馈 2026-11-04 第 7 项）。
/// 拆出原因：宪法 §7 单文件 ≤500 行（gateway.dart 已超线）。
///
/// 3.0.x 起所有有帧等价物的 REST 均已删除：工作区写、agent-presets、
/// select-agent-preset、plugin-inventory、questions、subagent-history、
/// 大消息发送等一律走 `/ws/mobile` 帧；本文件只保留例外路径的纯读与分块帧发送。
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

/// 从老桥 REST 错误响应体 `error.code` 取码（只服务 3.0 之前的老桥回退：
/// 3.0.0 桥已删除 `GET /api/v1/roots` 与 `GET /api/v1/roots/resolve`，
/// 新桥只走 `root-resolve` / `roots-list` 帧）。
///
/// 旧 REST 的 404 在响应体 `error.code` 里区分两种原因（HTTP 状态码都是 404）：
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

/// 老桥（<3.0）不认 `roots-list` / `root-resolve` 帧时回这两个码；
/// 只有它们才回退已删除的 REST（新桥 3.0.0 起 REST 端点已不存在）。
bool _rootFrameUnsupported(RequestException e) =>
    e.code == 'UNKNOWN_TYPE' || e.code == 'NOT_IMPLEMENTED';

/// `root-resolve` 帧的错误码 → 客户端统一错误码。
///
/// 帧错误形 `{kind:'error', data:{code, message, statusCode, requestType}}`：
/// `PATH_NOT_FOUND`（404）→ `FILE_NOT_FOUND`；`PATH_OUTSIDE_ROOTS`（404）→
/// `FILE_OUTSIDE_ROOTS`。其它错误码原样抛出，不擅改语义。
RequestException mapRootResolveError(RequestException e) {
  switch (e.code) {
    case 'PATH_NOT_FOUND':
      return RequestException('FILE_NOT_FOUND', L10n.tr('bridge-net.s207'));
    case 'PATH_OUTSIDE_ROOTS':
      return RequestException(
        'FILE_OUTSIDE_ROOTS',
        L10n.tr('bridge-net.s208'),
      );
    default:
      return e;
  }
}

/// `root-resolved` 帧 data → [ResolvedFile]；`kind` 非 `file` 抛 `NOT_FILE`
/// （目录等不是可打开的字节文件）。形状：
/// `{rootId, path, kind, size, modifiedAt, contentType}`（路径是根内相对路径）。
ResolvedFile parseRootResolved(Map<String, dynamic> j) {
  final kind = j['kind'];
  if (kind != 'file') {
    throw RequestException('NOT_FILE', L10n.tr('bridge-net.s86'));
  }
  return ResolvedFile(
    rootId: (j['rootId'] ?? '') as String,
    path: (j['path'] ?? '') as String,
    size: (j['size'] as num?)?.toInt(),
    modifiedAt: (j['modifiedAt'] as num?)?.toInt(),
    contentType: j['contentType'] as String?,
  );
}

/// 宿主绝对路径 → 已登记根内相对路径 + 元数据。
///
/// 3.0.x 起走 `/ws/mobile` 的 `root-resolve` 帧 → `root-resolved` 帧
/// （bridge `docs/project/API.md`：`root-resolve` → `root-resolved`）；
/// `GET /api/v1/roots/resolve` 已在 3.0.0 桥删除，仅在老桥回 `UNKNOWN_TYPE` /
/// `NOT_IMPLEMENTED` 时降级 REST。
Future<ResolvedFile> gatewayResolvePath(
  GatewayClient gateway,
  String absolutePath,
) async {
  try {
    final r = await gateway.request('root-resolve', {'path': absolutePath});
    return parseRootResolved(r);
  } on RequestException catch (e) {
    if (_rootFrameUnsupported(e)) {
      return _gatewayResolvePathRest(gateway, absolutePath);
    }
    throw mapRootResolveError(e);
  }
}

/// 老桥降级：REST GET /api/v1/roots/resolve?path=<绝对路径>
/// （openapi.yaml:151-177，3.0.0 桥已删，只服务 3.0 之前的老桥）。
Future<ResolvedFile> _gatewayResolvePathRest(
  GatewayClient gateway,
  String absolutePath,
) async {
  final token = gateway.token;
  if (token == null || token.isEmpty) {
    throw RequestException('NO_TOKEN', L10n.tr('bridge-net.s12'));
  }
  final base = gateway.baseUrl.replaceAll(RegExp(r'/+$'), '');
  final uri = Uri.parse(
    '$base/api/v1/roots/resolve?path=${Uri.encodeComponent(absolutePath)}',
  );
  final httpClient = http.Client();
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
    return parseRootResolved(j);
  } on TimeoutException {
    throw RequestException('TIMEOUT', L10n.tr('bridge-net.s87'));
  } finally {
    httpClient.close();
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

/// 已登记的工作区根清单。3.0.x 起走 `/ws/mobile` 的 `roots-list` 帧
/// （`{roots: [{id, label, createdAt}]}`，绝对路径不下发）；老桥回
/// `UNKNOWN_TYPE` / `NOT_IMPLEMENTED` 时降级 REST `GET /api/v1/roots`。
/// @ 文件补全用：先拿根，再对各根列目录。
Future<List<GatewayRoot>> gatewayListRoots(GatewayClient gateway) async {
  try {
    final r = await gateway.request('roots-list', const <String, dynamic>{});
    final items = r['roots'];
    if (items is! List) {
      throw RequestException('BAD_REPLY', L10n.tr('bridge-net.s88'));
    }
    return [
      for (final it in items)
        if (it is Map)
          GatewayRoot(
            id: (it['id'] ?? '') as String,
            label: (it['label'] ?? '') as String,
          ),
    ];
  } on RequestException catch (e) {
    if (_rootFrameUnsupported(e)) {
      return _gatewayListRootsRest(gateway);
    }
    rethrow;
  }
}

/// 老桥降级：REST GET /api/v1/roots（3.0.0 桥已删，只服务老桥）。
Future<List<GatewayRoot>> _gatewayListRootsRest(
  GatewayClient gateway,
) async {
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
