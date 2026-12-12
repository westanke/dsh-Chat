/// 工作区变更投影（能力位 `workspace-changes-v1`）的客户端模型与帧封装。
///
/// 协议事实来源（dsh-remote-bridge，2026-12-03 HEAD）：
/// - `src/host/ws-workspace-changes.ts:108-132`：`workspace-changes-summary` 应答
///   `{requestId, sessionId, seq, summary:{turn,total,added,deleted,files[]}}`；
///   刻意**不返回**摘要里的 `cwd` 与快照 ID（同文件 :120）。
/// - `src/host/ws-workspace-changes.ts:136-142`：`workspace-changes-diff` 应答
///   `{requestId, sessionId, seq, index, diff}`。
/// - `src/host/ws-workspace-changes.ts:39-47/50-58`：文件行与摘要结构；
///   `binary` / `oversized` 可缺席（`added/deleted` 的 0 **不代表未改动**）。
/// - `src/host/ws-workspace-changes.ts:60-82`：差异块 `{oldStart,oldLines,
///   newStart,newLines,lines[]}`（每行保留 `+` / `-` / 空格 前缀），单文件差异
///   按 `kind:'text'|'binary'|'oversized'` 分家，`coarse` 只在 text 上出现。
/// - `src/host/ws-workspace-changes.ts:161-168/198-202`：`FORBIDDEN_SCOPE` 与
///   体积预算错误码的来源。
/// - `src/host/capabilities.ts:134-136`：能力位名字。
/// - `docs/project/API.md:1203` 同族的 `agent-team` / `subagents` 行是本帧族的
///   邻居条目；本文件只覆盖工作区变更两帧。
///
/// 纯协议层：零 Flutter 依赖，不画界面；`files` 的**数组下标**就是
/// `workspace-changes-diff` 的 `index` 句柄（`ws-workspace-changes.ts:120`）。
library;

import '../design/l10n.dart';
import 'capabilities.dart';
import 'gateway.dart';

/// 摘要帧名（`src/host/ws-protocol.ts:232-233,325` 客户端帧、`:400-401` 应答 kind）。
const String workspaceChangesSummaryFrame = 'workspace-changes-summary';

/// 单文件差异帧名（`src/host/ws-protocol.ts:232-233,325` 客户端帧、`:400-401` 应答 kind）。
const String workspaceChangesDiffFrame = 'workspace-changes-diff';

/// 桥内部 diff 查询超时 30s（`ws-workspace-changes.ts:37`）。
///
/// 客户端必须比它等得更久，否则会在桥还在算差异时先抛 TIMEOUT。
const Duration workspaceChangesDiffTimeout = Duration(seconds: 45);

/// 摘要应答的体积预算 1 MiB（`ws-workspace-changes.ts:33`）。
const int workspaceChangesSummaryMaxBytes = 1 << 20;

/// 差异应答的体积预算 4 MiB（`ws-workspace-changes.ts:35`）。
const int workspaceChangesDiffMaxBytes = 4 << 20;

int? _intOf(Object? raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  return null;
}

bool? _boolOrNull(Object? raw) => raw is bool ? raw : null;

String _str(Map<String, dynamic> json, String key, [String fallback = '']) {
  final value = json[key];
  return value is String ? value : fallback;
}

/// 摘要里的一个被改动文件（`ws-workspace-changes.ts:39-47`）。
///
/// `binary` / `oversized` 为 null = 桥没有下发这个键（不是 false）。
class ChangedFile {
  const ChangedFile({
    required this.path,
    required this.display,
    required this.added,
    required this.deleted,
    this.binary,
    this.oversized,
  });

  factory ChangedFile.fromJson(Map<String, dynamic> json) => ChangedFile(
    path: _str(json, 'path'),
    display: _str(json, 'display', _str(json, 'path')),
    added: _intOf(json['added']) ?? 0,
    deleted: _intOf(json['deleted']) ?? 0,
    binary: _boolOrNull(json['binary']),
    oversized: _boolOrNull(json['oversized']),
  );

  /// 工作区相对路径（diff 请求拿它核对句柄）。
  final String path;

  /// 展示名：桥给的可读文件名，缺席时退回 [path]。
  final String display;

  final int added;
  final int deleted;

  /// 二进制文件：行级数字是 0/0，不代表没改动。
  final bool? binary;

  /// 超出单文件比较预算：只能提示「文件过大」。
  final bool? oversized;

  bool get isBinary => binary == true;
  bool get isOversized => oversized == true;

  /// 显式序列化（宪法 §7：帧模型可 round-trip）。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'path': path,
    'display': display,
    'added': added,
    'deleted': deleted,
    if (binary != null) 'binary': binary,
    if (oversized != null) 'oversized': oversized,
  };
}

/// 一轮改动摘要的内层结构：`data.summary`（`ws-workspace-changes.ts:50-58`）。
///
/// 字段名与桥逐字一致；桥刻意不下发 `cwd` / `snapshot`，模型里也不臆造。
class WorkspaceChangeSummary {
  const WorkspaceChangeSummary({
    required this.turn,
    required this.total,
    required this.added,
    required this.deleted,
    this.files = const <ChangedFile>[],
  });

  factory WorkspaceChangeSummary.fromJson(Map<String, dynamic> json) {
    final rawFiles = json['files'];
    final files = <ChangedFile>[];
    if (rawFiles is List) {
      for (final item in rawFiles) {
        if (item is Map) {
          files.add(ChangedFile.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    return WorkspaceChangeSummary(
      turn: _intOf(json['turn']) ?? 0,
      total: _intOf(json['total']) ?? 0,
      added: _intOf(json['added']) ?? 0,
      deleted: _intOf(json['deleted']) ?? 0,
      files: files,
    );
  }

  /// 轮次序号（与请求里的 `seq` 同一坐标系）。
  final int turn;

  /// 改动文件总数（与 `files.length` 一致；桥单独给出便于列表前缀）。
  final int total;

  final int added;
  final int deleted;

  /// 被改动的文件；**下标即 diff 请求的 `index`**。
  final List<ChangedFile> files;

  /// 按 [index] 取文件；越界返回 null（UI 用它把 diff 结果对回行）。
  ChangedFile? fileAt(int index) =>
      index >= 0 && index < files.length ? files[index] : null;

  /// 显式序列化（`data.summary` 形状）。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'turn': turn,
    'total': total,
    'added': added,
    'deleted': deleted,
    'files': <Map<String, dynamic>>[for (final f in files) f.toJson()],
  };
}

/// 统一差异块（`ws-workspace-changes.ts:60-67`）。
///
/// `lines` 里每行**自带** `+` / `-` / 空格 前缀（桥原样保留，客户端不要再加）。
class DiffHunk {
  const DiffHunk({
    required this.oldStart,
    required this.oldLines,
    required this.newStart,
    required this.newLines,
    this.lines = const <String>[],
  });

  factory DiffHunk.fromJson(Map<String, dynamic> json) {
    final rawLines = json['lines'];
    return DiffHunk(
      oldStart: _intOf(json['oldStart']) ?? 0,
      oldLines: _intOf(json['oldLines']) ?? 0,
      newStart: _intOf(json['newStart']) ?? 0,
      newLines: _intOf(json['newLines']) ?? 0,
      lines: rawLines is List
          ? <String>[
              for (final line in rawLines)
                if (line is String) line,
            ]
          : const <String>[],
    );
  }

  final int oldStart;
  final int oldLines;
  final int newStart;
  final int newLines;

  /// 行文本，保留统一 diff 前缀。
  final List<String> lines;

  /// 标准 hunk 头（`@@ -a,b +c,d @@`）。
  String get header => '@@ -$oldStart,$oldLines +$newStart,$newLines @@';

  /// 显式序列化。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'oldStart': oldStart,
    'oldLines': oldLines,
    'newStart': newStart,
    'newLines': newLines,
    'lines': lines,
  };
}

/// 单文件差异的 `kind` 线值（`ws-workspace-changes.ts:69-82`）。
enum WorkspaceDiffKind {
  text('text'),
  binary('binary'),
  oversized('oversized'),

  /// 防御口：桥以后新增 kind 时不至于抛异常，UI 用 [label] 原样提示。
  unknown('unknown');

  const WorkspaceDiffKind(this.wire);

  final String wire;

  /// 面向用户的短标签（随界面语言切换）。
  String get label => switch (this) {
    WorkspaceDiffKind.text => L10n.tr('bridge-core.s23'),
    WorkspaceDiffKind.binary => L10n.tr('bridge-core.s24'),
    WorkspaceDiffKind.oversized => L10n.tr('bridge-core.s25'),
    WorkspaceDiffKind.unknown => L10n.tr('bridge-core.s26'),
  };

  static WorkspaceDiffKind fromWire(Object? raw) {
    final value = raw is String ? raw : '';
    for (final kind in WorkspaceDiffKind.values) {
      if (kind.wire == value) return kind;
    }
    return WorkspaceDiffKind.unknown;
  }
}

/// 单文件差异：`data.diff`（`ws-workspace-changes.ts:69-82`）。
///
/// text 带 `before` / `after` / `hunks` / `coarse`；binary 与 oversized 只有
/// `kind` / `path` / `display`，所以 [before] 等字段按 kind 缺席是如实表达。
class WorkspaceChangeDiff {
  const WorkspaceChangeDiff({
    required this.kind,
    required this.path,
    required this.display,
    this.before,
    this.after,
    this.hunks = const <DiffHunk>[],
    this.coarse = false,
  });

  factory WorkspaceChangeDiff.fromJson(Map<String, dynamic> json) {
    final rawHunks = json['hunks'];
    final hunks = <DiffHunk>[];
    if (rawHunks is List) {
      for (final item in rawHunks) {
        if (item is Map) {
          hunks.add(DiffHunk.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    return WorkspaceChangeDiff(
      kind: WorkspaceDiffKind.fromWire(json['kind']),
      path: _str(json, 'path'),
      display: _str(json, 'display', _str(json, 'path')),
      before: json['before'] is String ? json['before'] as String : null,
      after: json['after'] is String ? json['after'] as String : null,
      hunks: hunks,
      coarse: json['coarse'] == true,
    );
  }

  final WorkspaceDiffKind kind;

  /// 工作区相对路径（与摘要文件行一致）。
  final String path;

  /// 展示名；缺席时退回 [path]。
  final String display;

  /// 改动前的整份文本（只有 text 有）。
  final String? before;

  /// 改动后的整份文本（只有 text 有）。
  final String? after;

  /// 行级差异；binary / oversized 为空表。
  final List<DiffHunk> hunks;

  /// 行比较超时降级为整文件替换（`ws-workspace-changes.ts:78-79`）。
  final bool coarse;

  bool get isText => kind == WorkspaceDiffKind.text;

  /// 把 hunks 渲染成纯文本（换行分隔），没有差异时返回空串。
  String get renderedHunks => renderDiffHunks(hunks);

  /// 显式序列化（`data.diff` 形状）。
  ///
  /// 只有 text 才带 `before/after/hunks/coarse`，与桥的判别联合一致；
  /// 用「字段是否真的存在」判断，避免给 binary 造出不存在的键。
  Map<String, dynamic> toJson() {
    final hasTextBody =
        before != null || after != null || hunks.isNotEmpty || coarse;
    return <String, dynamic>{
      'kind': kind.wire,
      'path': path,
      'display': display,
      if (hasTextBody) 'before': before ?? '',
      if (hasTextBody) 'after': after ?? '',
      if (hasTextBody)
        'hunks': <Map<String, dynamic>>[for (final h in hunks) h.toJson()],
      if (hasTextBody) 'coarse': coarse,
    };
  }
}

/// 把 hunk 列表渲染成纯文本 diff（无 widget、无样式，便于预览与复制）。
///
/// 每个 hunk 先给一行 `@@ -a,b +c,d @@`，随后是自带上缀后的原始行。
String renderDiffHunks(List<DiffHunk> hunks) {
  final out = <String>[];
  for (final hunk in hunks) {
    out.add(hunk.header);
    out.addAll(hunk.lines);
  }
  return out.join('\n');
}

/// 工作区变更帧的错误码 → 用户能照着做的一句中文（`ws-workspace-changes.ts:25-30`）。
///
/// 无副作用的纯函数：调用方可以拿它给任意 [RequestException] 补文案。
RequestException workspaceChangesError(RequestException error) {
  final text = switch (error.code) {
    'bad-request' || 'BAD_REQUEST' => L10n.tr('bridge-core.s27'),
    'FORBIDDEN_SCOPE' => L10n.tr('bridge-core.s28'),
    'SESSION_NOT_FOUND' => L10n.tr('bridge-core.s29'),
    'workspace-changes-unavailable' => L10n.tr('bridge-core.s30'),
    'workspace-changes-missing' => L10n.tr('bridge-core.s31'),
    'workspace-changes-failed' => L10n.tr('bridge-core.s32'),
    'workspace-changes-response-too-large' => L10n.tr('bridge-core.s33'),
    'BAD_REPLY' => L10n.tr('bridge-core.s34'),
    'TIMEOUT' => L10n.tr('bridge-core.s35'),
    'NOT_CONNECTED' => L10n.tr('bridge-core.s36'),
    _ =>
      error.message.isEmpty
          ? L10n.tr('bridge-core.s37', {'code': error.code})
          : error.message,
  };
  return RequestException(
    error.code,
    text,
    retryable: error.retryable,
    statusCode: error.statusCode,
    details: error.details,
  );
}

extension GatewayWorkspaceChanges on GatewayClient {
  /// 本桥是否支持工作区变更：能力位**且**帧在 `hello.frames` 里。
  ///
  /// 只看能力位不够——能力位与传输解耦（`gateway.dart` 的 `supportedFrames`
  /// 注释）；两者都过才发帧。
  bool get supportsWorkspaceChanges =>
      hasCapability(DsCapabilities.workspaceChanges) &&
      hasFrame(workspaceChangesSummaryFrame);

  /// 读一轮改动摘要（`workspace-changes-summary`）。
  ///
  /// [seq] 是非负的持久事件序号（`ws-workspace-changes.ts:182-187`）。
  /// 返回的 [WorkspaceChangeSummary.files] 下标即后续 diff 请求的 `index`。
  Future<WorkspaceChangeSummary> workspaceChangesSummary(
    String sessionId, {
    required int seq,
  }) async {
    _requireWorkspaceChanges();
    if (sessionId.isEmpty) {
      throw RequestException('bad-request', L10n.tr('bridge-core.s38'));
    }
    if (seq < 0) {
      throw RequestException('bad-request', L10n.tr('bridge-core.s39'));
    }
    try {
      final data = await request(workspaceChangesSummaryFrame, {
        'sessionId': sessionId,
        'seq': seq,
      });
      final raw = data['summary'];
      if (raw is! Map) {
        throw RequestException('BAD_REPLY', L10n.tr('bridge-core.s40'));
      }
      return WorkspaceChangeSummary.fromJson(Map<String, dynamic>.from(raw));
    } on RequestException catch (error) {
      throw workspaceChangesError(error);
    }
  }

  /// 读单文件行级差异（`workspace-changes-diff`）。
  ///
  /// [index] 是 [WorkspaceChangeSummary.files] 的数组下标；桥内部 diff 查询
  /// 上限 30s（`ws-workspace-changes.ts:37`），这里放宽到
  /// [workspaceChangesDiffTimeout] 再取。
  Future<WorkspaceChangeDiff> workspaceChangesDiff(
    String sessionId, {
    required int seq,
    required int index,
  }) async {
    _requireWorkspaceChanges();
    if (sessionId.isEmpty) {
      throw RequestException('bad-request', L10n.tr('bridge-core.s38'));
    }
    if (seq < 0) {
      throw RequestException('bad-request', L10n.tr('bridge-core.s39'));
    }
    if (index < 0) {
      throw RequestException('bad-request', L10n.tr('bridge-core.s41'));
    }
    try {
      final data = await requestWithTimeout(workspaceChangesDiffFrame, {
        'sessionId': sessionId,
        'seq': seq,
        'index': index,
      }, workspaceChangesDiffTimeout);
      final raw = data['diff'];
      if (raw is! Map) {
        throw RequestException('BAD_REPLY', L10n.tr('bridge-core.s42'));
      }
      return WorkspaceChangeDiff.fromJson(Map<String, dynamic>.from(raw));
    } on RequestException catch (error) {
      throw workspaceChangesError(error);
    }
  }

  void _requireWorkspaceChanges() {
    // 能力位与 hello.frames 必须同时具备（与 supportsWorkspaceChanges 同口径）：
    // 桥声明了能力位但没把这帧放进 hello.frames 时，发出去只会换回 NOT_SUPPORTED
    // 或干等到超时，不如本地直接拒掉。
    if (!hasCapability(DsCapabilities.workspaceChanges) ||
        !hasFrame(workspaceChangesSummaryFrame)) {
      throw RequestException('NOT_SUPPORTED', L10n.tr('bridge-core.s43'));
    }
  }
}
