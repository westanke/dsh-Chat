/// 应用新版本检测（真机反馈 2026-11-04 第 9 项）。
///
/// 发布通道：release.sh 把 `dsh-Chat-v<VER>.apk` 同时发到 Gitee、AtomGit 与
/// GitHub Release（tag `v<name>`，见 scripts/release.sh）。国内直连 GitHub
/// 不稳定，所以三源都探测：Gitee（国内主站）→ AtomGit（国内备站，2026-12-12
/// 接入）→ GitHub（国外兜底），都失败抛异常（UI 提示「检查失败」）。
///
/// 对比口径：tag_name（`v1.0.0`）去掉 `v` 前缀后按语义化版本三段比较。
/// 下载交给原生 DownloadManager（platform.dart 的 downloadApk，零权限）。
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

const _repo = 'westanke/dsh-Chat';

/// AtomGit 备站仓库（三远端拓扑与 Gitee 同批发布，见 AGENTS.md §10）。
const _repoAtomgit = 'westanke163/dsh-Chat';

/// 一条可下载的发布信息。
class ReleaseInfo {
  const ReleaseInfo({
    required this.tag,
    required this.apkUrl,
    required this.apkName,
    this.size,
    this.sha256,
    this.notes,
  });

  final String tag; // 如 v1.0.1
  final String apkUrl;
  final String apkName;
  final int? size; // 字节；API 给了才有
  final String? sha256; // SHA256SUMS.txt 或发布正文里给了才有
  final String? notes; // 发布正文（Markdown 纯文本用）

  /// 语义化版本三段（tag 去 v 前缀；解析失败回 0.0.0）。
  List<int> get versionParts {
    final t = tag.startsWith('v') ? tag.substring(1) : tag;
    final parts = t.split('.');
    return [
      for (var i = 0; i < 3; i++)
        i < parts.length ? int.tryParse(parts[i]) ?? 0 : 0,
    ];
  }
}

/// 拉最新发布：Gitee → AtomGit → GitHub 依次探测，都失败抛 Exception。
/// [client] 仅供测试注入 MockClient，生产用默认 http.Client。
///
/// ⚠️ 先问**发布列表**、自己挑版本号最高的那条，而不是只信 `releases/latest`
/// （2026-12-04 实测）：`latest` 取的是**最后创建**的 Release，不是版本号最大的。
/// 那天为了腾 Gitee 附件配额删了六个旧版本又用同样的 tag 重建，`latest` 就变成了
/// `v1.0.28`（没有 APK），客户端据此判断「已是最新」——更新检查静默失效，
/// 而界面上看不出任何异常。列表接口带 `assets`，按语义化版本挑最高的一条即可，
/// 与「谁最后被创建」无关。
///
/// 2026-12-12：列表 `per_page` 用 100——Gitee 列表按创建时间倒序，`per_page=30`
/// 在发布数超过 30 条后会**截掉最新批次**（当天 v1.0.60 排在第 34 位，客户端
/// 在 30 条里只能挑到 v1.0.59，对最新版本静默失效）；GitHub 与 AtomGit 同理。
Future<ReleaseInfo> fetchLatestRelease({http.Client? client}) async {
  final c = client ?? http.Client();

  /// 探测一个源：先列表（挑版本号最高的带 APK 的一条），列表失败/无 APK
  /// 再退回该源的 `releases/latest`。
  Future<ReleaseInfo?> probe(String host, String path) async {
    try {
      final r = await c
          .get(
            Uri.parse('https://$host$path?per_page=100'),
            headers: const {'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) {
        final rel = _newestWithApk(jsonDecode(r.body));
        if (rel != null) return rel;
      }
    } on Exception {
      // 落到该源的 latest 接口。
    }
    try {
      final r = await c
          .get(
            Uri.parse('https://$host$path/latest'),
            headers: const {'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) {
        return _releaseFromJson(jsonDecode(r.body), gitee: true);
      }
    } on Exception {
      // 落到下一个源。
    }
    return null;
  }

  // Gitee（国内主站）→ AtomGit（国内备站）→ GitHub（国外兜底）。
  final rel = await probe('gitee.com', '/api/v5/repos/$_repo/releases') ??
      await probe('atomgit.com', '/api/v5/repos/$_repoAtomgit/releases') ??
      await probe('api.github.com', '/repos/$_repo/releases');
  if (rel == null) {
    throw Exception('release check failed (gitee+atomgit+github)');
  }
  return rel;
}

/// 从发布列表里挑「版本号最高、且有 APK 资产」的那条。
/// 列表顺序不可信（Gitee 按创建时间倒序），所以逐个比较；没有可用条目返回 null。
ReleaseInfo? _newestWithApk(Object? body) {
  final list = body is List ? body : (body is Map ? <Object?>[body] : const []);
  ReleaseInfo? best;
  for (final raw in list) {
    final rel = _releaseFromJson(raw, gitee: true);
    if (rel == null) continue;
    if (best == null || isNewerVersion(rel.versionParts, best.versionParts)) {
      best = rel;
    }
  }
  return best;
}

/// 从 Gitee/GitHub 的 release JSON 里挑出 APK 资产。
/// 两站形状一致：tag_name / body / assets[]{name,browser_download_url,size}。
ReleaseInfo? _releaseFromJson(Object? body, {required bool gitee}) {
  if (body is! Map) return null;
  final tag = (body['tag_name'] ?? '') as String;
  if (tag.isEmpty) return null;
  final assets = body['assets'];
  if (assets is! List) return null;
  for (final a in assets) {
    if (a is! Map) continue;
    final name = (a['name'] ?? '') as String;
    // 历史命名两套都放行：release.sh 的 dsh-Chat-v*.apk 与
    // sync-gitee-release.sh 的 dshchat-*_N-android.apk（注意 dsh-chat- 与
    // dshchat- 是两个不同前缀，都要显式匹配）。
    if (!name.endsWith('.apk')) continue;
    final lower = name.toLowerCase();
    if (!lower.startsWith('dsh-chat-') && !lower.startsWith('dshchat-')) {
      continue;
    }
    final url = (a['browser_download_url'] ?? '') as String;
    if (url.isEmpty) continue;
    return ReleaseInfo(
      tag: tag,
      apkUrl: url,
      apkName: name,
      size: a['size'] is int ? a['size'] as int : null,
      notes: (body['body'] ?? '') as String,
    );
  }
  return null;
}

/// a 是否比 b 新（语义化三段逐位比较）。
bool isNewerVersion(List<int> a, List<int> b) {
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}
