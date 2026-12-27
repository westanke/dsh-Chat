/// 手机端 Git / GitHub PR 封闭动词的客户端协议层（LOCAL-01）。
///
/// 事实来源：dsh-remote-bridge `src/host/git-service.ts`、`src/host/git-pr.ts`、
/// `src/host/ws-git.ts`、`docs/api/asyncapi.yaml`（能力位 `git-v1`）。
///
/// 纪律：只发封闭动词，绝不把用户输入的 git 子命令、URL、host 或 force 开关
/// 拼进帧；工作区 ID 由客户端从已可见的工作区列表里取，仓库归属与路径安全
/// 由桥侧校验，错误经 `error` 帧返回语义码。
library;

import '../design/l10n.dart';
import 'gateway.dart';

/// Git 能力位（与桥 `src/host/capabilities.ts` 逐字一致）。
const String gitCapability = 'git-v1';

/// 一条带增删与二进制标记的文件变更。
class GitFileChange {
  const GitFileChange({
    required this.path,
    this.oldPath,
    this.additions = 0,
    this.deletions = 0,
    this.binary = false,
    this.untracked = false,
    this.conflicted = false,
    this.staged = false,
    this.unstaged = false,
  });

  factory GitFileChange.fromJson(Map<String, dynamic> j) => GitFileChange(
        path: (j['path'] ?? '') as String,
        oldPath: j['oldPath'] as String?,
        additions: (j['additions'] as num?)?.toInt() ?? 0,
        deletions: (j['deletions'] as num?)?.toInt() ?? 0,
        binary: j['binary'] == true,
        untracked: j['untracked'] == true,
        conflicted: j['conflicted'] == true,
        staged: j['staged'] == true,
        unstaged: j['unstaged'] == true,
      );

  final String path;
  final String? oldPath;
  final int additions;
  final int deletions;
  final bool binary;
  final bool untracked;
  final bool conflicted;
  final bool staged;
  final bool unstaged;
}

/// 一条提交（log / show 共用）。
class GitCommitInfo {
  const GitCommitInfo({
    required this.hash,
    required this.shortHash,
    this.author = '',
    this.email = '',
    this.date = '',
    this.subject = '',
    this.files = const [],
  });

  factory GitCommitInfo.fromJson(Map<String, dynamic> j) => GitCommitInfo(
        hash: (j['hash'] ?? '') as String,
        shortHash: (j['shortHash'] ?? '') as String,
        author: (j['author'] ?? '') as String,
        email: (j['email'] ?? '') as String,
        date: (j['date'] ?? '') as String,
        subject: (j['subject'] ?? '') as String,
        files: [
          if (j['files'] is List)
            for (final f in j['files'] as List)
              if (f is Map) GitFileChange.fromJson(Map<String, dynamic>.from(f)),
        ],
      );

  final String hash;
  final String shortHash;
  final String author;
  final String email;
  final String date;
  final String subject;
  final List<GitFileChange> files;
}

/// Git 仓库摘要（git-repo / git-overview 共用）。
class GitRepoInfo {
  const GitRepoInfo({
    required this.name,
    required this.branch,
    this.detached = false,
    this.head,
    this.upstream,
    this.ahead,
    this.behind,
    this.dirtyCount = 0,
    this.conflictedCount = 0,
    this.origin,
  });

  factory GitRepoInfo.fromJson(Map<String, dynamic> j) => GitRepoInfo(
        name: (j['name'] ?? '') as String,
        branch: (j['branch'] ?? '') as String,
        detached: j['detached'] == true,
        head: j['head'] as String?,
        upstream: j['upstream'] as String?,
        ahead: (j['ahead'] as num?)?.toInt(),
        behind: (j['behind'] as num?)?.toInt(),
        dirtyCount: (j['dirtyCount'] as num?)?.toInt() ?? 0,
        conflictedCount: (j['conflictedCount'] as num?)?.toInt() ?? 0,
        origin: j['origin'] as String?,
      );

  final String name;
  final String branch;
  final bool detached;
  final String? head;
  final String? upstream;
  final int? ahead;
  final int? behind;
  final int dirtyCount;
  final int conflictedCount;
  final String? origin;
}

/// 客户端 Git 帧族（extension on [GatewayClient]）。
extension GitFrames on GatewayClient {
  /// 读动词统一入口：同名 kind 回同名帧，带 requestId 回显。
  Future<Map<String, dynamic>> gitRead(
    String verb, {
    required String workspaceId,
    String? repo,
    String? path,
    bool? staged,
    String? commit,
    int? limit,
    int? skip,
    String? hash,
  }) async {
    const allowed = <String>{
      'git-repo', 'git-status', 'git-diff', 'git-log', 'git-show',
      'git-branches', 'git-overview',
    };
    if (!allowed.contains(verb)) {
      throw ArgumentError('Unsupported git read verb: $verb');
    }
    return request(verb, <String, dynamic>{
      'workspaceId': workspaceId,
      'repo': ?repo,
      'path': ?path,
      'staged': ?staged,
      'commit': ?commit,
      'limit': ?limit,
      'skip': ?skip,
      'hash': ?hash,
    });
  }

  /// 暂存 / 取消暂存：paths 或 all 二选一。
  Future<void> gitStage(
    String verb, {
    required String workspaceId,
    List<String>? paths,
    bool all = false,
  }) async {
    if (verb != 'git-stage' && verb != 'git-unstage') {
      throw ArgumentError('Unsupported git stage verb: $verb');
    }
    if (!all && (paths == null || paths.isEmpty)) {
      throw ArgumentError(L10n.tr('bridge-core.s200'));
    }
    await request(verb, <String, dynamic>{
      'workspaceId': workspaceId,
      if (all) 'all': true else 'paths': paths,
    });
  }

  /// 只提交已暂存那批；桥侧挡冲突与空暂存。
  Future<String?> gitCommit(String workspaceId, String message) async {
    final reply = await request('git-commit', <String, dynamic>{
      'workspaceId': workspaceId,
      'message': message,
    });
    return reply['hash'] as String?;
  }

  /// 切本地分支或新建；桥侧挡 detached 与脏工作区。
  Future<void> gitCheckout(String workspaceId, String branch, {bool create = false}) async {
    await request('git-checkout', <String, dynamic>{
      'workspaceId': workspaceId,
      'branch': branch,
      if (create) 'create': true,
    });
  }

  /// 推当前分支到上游（永不 force）。
  Future<void> gitPush(String workspaceId) async {
    await request('git-push', <String, dynamic>{'workspaceId': workspaceId});
  }

  /// AI 写提交信息：只返回文案，不提交不推送。
  Future<String> gitCommitMessage(String workspaceId, String provider, String model) async {
    final reply = await request('git-commit-message', <String, dynamic>{
      'workspaceId': workspaceId,
      'provider': provider,
      'model': model,
    });
    return (reply['message'] ?? '') as String;
  }

  /// GitHub PR 封闭动词（能力位 git-v1）。
  Future<Map<String, dynamic>> gitPr(
    String verb, {
    required String workspaceId,
    int? pr,
    String? state,
    String? method,
  }) async {
    const allowed = <String>{
      'git-prs', 'git-pr-checks', 'git-pr-ready', 'git-pr-merge', 'git-pr-comments',
    };
    if (!allowed.contains(verb)) {
      throw ArgumentError('Unsupported git PR verb: $verb');
    }
    return request(verb, <String, dynamic>{
      'workspaceId': workspaceId,
      'pr': ?pr,
      'state': ?state,
      'method': ?method,
    });
  }
}
