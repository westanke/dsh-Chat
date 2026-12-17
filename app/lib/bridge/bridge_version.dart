/// 桥（dsh-remote-bridge）的版本信息：运行中的版本 vs 已发布的最新版本。
///
/// 事实来源（bridge 仓）：
/// - 运行版本：`GET /api/v1/healthz` → `{ ok, version, pluginVersion }`
///   （src/host/router.ts:239，PLUGIN_VERSION 见 src/shared/version.ts）。
/// - 已发布版本：Gitee/GitHub 的 latest release 的 `tag_name`（形如 `v2.19.0`）。
///   Gitee 为主站（国内直连），失败回退 GitHub。
///
/// 这里只取版本号做对比，不下载、不升级——桥跑在主机侧，客户端没法替它升级，
/// 所以提醒文案只说明「主机上的桥可以更新」。
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../design/l10n.dart';
import 'release_check.dart';

const String _giteeLatest =
    'https://gitee.com/api/v5/repos/westanke/dsh-remote-bridge/releases/latest';
const String _githubLatest =
    'https://api.github.com/repos/westanke/dsh-remote-bridge/releases/latest';

/// 读取当前连接的桥的运行版本（如 `2.19.0`）。
///
/// 读不到返回 null（离线、地址不可达、老桥没这字段）——调用方按「未知」展示，
/// 不当成 0.0.0 去比较（否则会误报「有新版」）。
Future<String?> fetchRunningBridgeVersion(
  String baseUrl, {
  http.Client? client,
}) async {
  final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
  if (base.isEmpty) return null;
  final own = client == null;
  final c = client ?? http.Client();
  try {
    final resp = await c
        .get(Uri.parse('$base/api/v1/healthz'))
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) return null;
    final body = jsonDecode(utf8.decode(resp.bodyBytes));
    if (body is! Map) return null;
    final v = (body['pluginVersion'] ?? '').toString().trim();
    return v.isEmpty ? null : v;
  } on Exception {
    return null;
  } finally {
    if (own) c.close();
  }
}

/// 连接成功的判据（用户 2026-12-16 口径）：**拿到服务端的桥版本才算连上**。
///
/// WS hello 通了只说明握手成功；只有 healthz 把 pluginVersion 读回来，
/// 才能确认这台桥真的在提供服务。读不到就抛这个异常，调用方把它显示在
/// 连接进度面板上（失败原因必须可见，面板不能靠定时器自己消失）。
class BridgeVersionUnavailableException implements Exception {
  const BridgeVersionUnavailableException();

  String get message => L10n.tr('shell.s37');

  @override
  String toString() => message;
}

/// 拿到桥版本则返回版本号；读不到抛 [BridgeVersionUnavailableException]。
Future<String> requireBridgeVersion(
  String baseUrl, {
  http.Client? client,
}) async {
  final v = await fetchRunningBridgeVersion(baseUrl, client: client);
  if (v == null || v.isEmpty) throw const BridgeVersionUnavailableException();
  return v;
}

/// 已发布的最新桥版本（如 `2.19.0`）；拉不到返回 null。
Future<String?> fetchLatestBridgeVersion({http.Client? client}) async {
  final own = client == null;
  final c = client ?? http.Client();
  try {
    final gitee = await c
        .get(Uri.parse(_giteeLatest), headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 8));
    if (gitee.statusCode == 200) {
      final v = _tagOf(jsonDecode(utf8.decode(gitee.bodyBytes)));
      if (v != null) return v;
    }
  } on Exception {
    // 落到 GitHub。
  }
  try {
    final gh = await c
        .get(
          Uri.parse(_githubLatest),
          headers: const {'Accept': 'application/vnd.github+json'},
        )
        .timeout(const Duration(seconds: 8));
    if (gh.statusCode != 200) return null;
    return _tagOf(jsonDecode(utf8.decode(gh.bodyBytes)));
  } on Exception {
    return null;
  } finally {
    if (own) c.close();
  }
}

/// release JSON 里的 `tag_name`（去 v 前缀）。
String? _tagOf(Object? body) {
  if (body is! Map) return null;
  final tag = (body['tag_name'] ?? '').toString().trim();
  if (tag.isEmpty) return null;
  return tag.startsWith('v') ? tag.substring(1) : tag;
}

/// 版本号三段（脏值按段补 0）。
List<int> bridgeVersionParts(String version) {
  final core = version.split('+').first.trim();
  final parts = core.split('.');
  return [
    for (var i = 0; i < 3; i++)
      i < parts.length ? int.tryParse(parts[i]) ?? 0 : 0,
  ];
}

/// 已发布的版本是否比运行中的版本新。
bool isBridgeOutdated({
  required String running,
  required String latest,
}) {
  if (running.trim().isEmpty || latest.trim().isEmpty) return false;
  return isNewerVersion(bridgeVersionParts(latest), bridgeVersionParts(running));
}
