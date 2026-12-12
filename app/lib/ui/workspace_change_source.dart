/// 工作区变更协议层 → 现有 UI 模型（`turn_changes.dart` / `code_diff.dart`）的适配。
///
/// 现状：`chat_change_card.dart` / `chat_diff_page.dart` 吃的是
/// `turn_changes.dart` 从工具入参本地推导的 `TurnChanges`，拿不到真实行号。
/// 桥已提供 `workspace-changes-v1`（`bridge/workspace_changes.dart`），本文件
/// 只做**映射与回退**，不另起一套 UI 模型、不画界面。
///
/// 映射规则：
/// - `WorkspaceChangeSummary.files[i]` → `FileChange`（下标仍是后续 diff 的 index）；
/// - `WorkspaceChangeDiff.hunks[].lines` 的 `+` / `-` / 空格前缀拆成
///   `CodeDiffLineType.add / del / ctx`，并把 oldStart/newStart 递增出的真实行号
///   填进 `CodeDiffLine.lineNo`；
/// - `binary` / `oversized` / `unknown` 不放空 diff，改为一行
///   `CodeDiffLine.note == true` 的占位说明；
/// - 桥不可用 / 请求失败时回退调用方给的本地 `TurnChanges`（见
///   [resolveWorkspaceChanges]），绝不白屏。
library;

import '../bridge/gateway.dart';
import '../bridge/workspace_changes.dart';
import '../design/l10n.dart';
import 'code_diff.dart';
import 'turn_changes.dart';

/// 数据来源：桥投影（有真实行号）或本地推导（行号未知）。
enum WorkspaceChangeOrigin { bridge, local }

/// `binary` 占位文案。
final String workspaceBinaryNote = L10n.tr('ui-misc.s19');

/// `oversized` 占位文案。
final String workspaceOversizedNote = L10n.tr('ui-misc.s20');

/// 未知 kind 的占位文案（桥以后新增 kind 时兜底）。
final String workspaceUnknownNote = L10n.tr('ui-misc.s21');

/// 一轮改动的最终视图：UI 吃的 [TurnChanges] + 来源标记。
class WorkspaceChangeData {
  const WorkspaceChangeData({
    required this.changes,
    required this.origin,
    this.summary,
    this.error,
  });

  /// 本地推导（桥不可用 / 失败时）。
  const WorkspaceChangeData.local(this.changes)
    : origin = WorkspaceChangeOrigin.local,
      summary = null,
      error = null;

  final TurnChanges changes;
  final WorkspaceChangeOrigin origin;

  /// 桥摘要（逐文件懒加载 diff 时按 index 回查），本地来源为 null。
  final WorkspaceChangeSummary? summary;

  /// 桥失败原因（卡片只弱化展示，不作为错误页）。
  final String? error;

  bool get fromBridge => origin == WorkspaceChangeOrigin.bridge;

  /// 卡片右上角的弱化来源文案。
  String get sourceLabel =>
      fromBridge ? L10n.tr('ui-misc.s22') : L10n.tr('ui-misc.s23');
}

/// 桥访问的最小接口：生产环境由 [GatewayWorkspaceChanges] 适配，
/// 测试注入假实现即可覆盖「支持/不支持/失败」三条路径。
abstract interface class WorkspaceChangesBackend {
  bool get supported;

  Future<WorkspaceChangeSummary> summary({required int seq});

  Future<WorkspaceChangeDiff> diff({required int seq, required int index});
}

/// 把 `GatewayClient` 的 `workspace-changes-v1` 扩展包成后端接口。
class GatewayWorkspaceChanges implements WorkspaceChangesBackend {
  const GatewayWorkspaceChanges(this.gateway, this.sessionId);

  final GatewayClient gateway;
  final String sessionId;

  @override
  bool get supported => gateway.supportsWorkspaceChanges;

  @override
  Future<WorkspaceChangeSummary> summary({required int seq}) =>
      gateway.workspaceChangesSummary(sessionId, seq: seq);

  @override
  Future<WorkspaceChangeDiff> diff({required int seq, required int index}) =>
      gateway.workspaceChangesDiff(sessionId, seq: seq, index: index);

  // 列表每帧重建时会新建一层包装：按 (网关, 会话) 判等，避免 ChangeCard
  // 误以为数据源换了而重复拉摘要。
  @override
  bool operator ==(Object other) =>
      other is GatewayWorkspaceChanges &&
      other.gateway == gateway &&
      other.sessionId == sessionId;

  @override
  int get hashCode => Object.hash(gateway, sessionId);
}

/// 卡片 / diff 页共用的数据源（依赖注入，UI 不直接摸网关）。
class WorkspaceChangeSource {
  const WorkspaceChangeSource(this.backend);

  final WorkspaceChangesBackend backend;

  bool get supported => backend.supported;

  /// 拉一轮摘要并映射；失败返回 null（调用方保留本地结果）。
  Future<TurnChanges?> loadSummary({
    required int seq,
    String? fallbackPath,
  }) async {
    final summary = await backend.summary(seq: seq);
    return turnChangesFromSummary(
      summary,
      anchorSeq: seq,
      fallbackPath: fallbackPath,
    );
  }

  /// 按摘要里的 index 懒加载单文件 diff。
  Future<FileChange> loadDiff({
    required int seq,
    required int index,
    ChangedFile? summaryFile,
  }) async {
    final diff = await backend.diff(seq: seq, index: index);
    return fileChangeFromDiff(diff, summaryFile: summaryFile);
  }

  @override
  bool operator ==(Object other) =>
      other is WorkspaceChangeSource && other.backend == backend;

  @override
  int get hashCode => backend.hashCode;
}

/// 「先桥、失败回退本地」的唯一入口。
///
/// 回退条件（任一命中即返回 [local]，不抛给 UI）：
/// - 没有数据源 / 桥不支持 `workspace-changes-v1`；
/// - 摘要请求抛错（超时、权限、坏形状、服务未启用…）；
/// - 桥返回空文件表但本地明明推导出了改动（多半是桥侧记录不完整）。
Future<WorkspaceChangeData?> resolveWorkspaceChanges({
  required WorkspaceChangeSource? source,
  required int seq,
  TurnChanges? local,
}) async {
  if (source == null || !source.supported) return _localOrNull(local);
  try {
    final summary = await source.backend.summary(seq: seq);
    if (summary.files.isEmpty && local != null && local.files.isNotEmpty) {
      return WorkspaceChangeData(
        changes: local,
        origin: WorkspaceChangeOrigin.local,
        error: L10n.tr('ui-misc.s24'),
      );
    }
    return WorkspaceChangeData(
      changes: turnChangesFromSummary(summary, anchorSeq: seq),
      origin: WorkspaceChangeOrigin.bridge,
      summary: summary,
    );
  } catch (error) {
    final message = workspaceChangeErrorMessage(error);
    if (local == null) return null;
    return WorkspaceChangeData(
      changes: local,
      origin: WorkspaceChangeOrigin.local,
      error: message,
    );
  }
}

WorkspaceChangeData? _localOrNull(TurnChanges? local) =>
    local == null ? null : WorkspaceChangeData.local(local);

/// 桥错误 → 用户能看懂的一句中文（错误码翻译已在协议层做过一次）。
String workspaceChangeErrorMessage(Object error) => switch (error) {
  RequestException(:final message) =>
    message.isEmpty ? L10n.tr('ui-misc.s25') : message,
  _ => L10n.tr('ui-misc.s25'),
};

/// 摘要 → `TurnChanges`。
TurnChanges turnChangesFromSummary(
  WorkspaceChangeSummary summary, {
  required int anchorSeq,
  String? fallbackPath,
}) {
  return TurnChanges(
    anchorSeq: anchorSeq,
    files: [
      for (final file in summary.files)
        fileChangeFromSummary(file, fallbackPath: fallbackPath),
    ],
  );
}

/// 摘要里的单个文件 → `FileChange`。
///
/// 摘要只有增删行数，没有行级内容：text 文件的 `hunks` 留空，由 diff 页
/// 按 index 懒加载；binary / oversized 直接给占位说明，避免画成空 diff。
FileChange fileChangeFromSummary(ChangedFile file, {String? fallbackPath}) {
  final path = file.path.isEmpty ? (fallbackPath ?? '') : file.path;
  final note = _summaryNote(file);
  return FileChange(
    path: path,
    created: false,
    hunks: note == null
        ? const <EditHunk>[]
        : <EditHunk>[
            EditHunk(
              index: 1,
              lines: <CodeDiffLine>[
                CodeDiffLine(CodeDiffLineType.ctx, note, note: true),
              ],
            ),
          ],
    added: file.added,
    removed: file.deleted,
  );
}

String? _summaryNote(ChangedFile file) {
  if (file.isBinary) return workspaceBinaryNote;
  if (file.isOversized) return workspaceOversizedNote;
  return null;
}

/// 单文件 diff → `FileChange`。
///
/// text：逐 hunk 转 [EditHunk]，行号按 oldStart/newStart 递增填入；
/// binary / oversized / unknown：一行占位说明（[summaryFile] 用来补增删行数，
/// 因为 diff 应答本身不带计数）。
FileChange fileChangeFromDiff(
  WorkspaceChangeDiff diff, {
  ChangedFile? summaryFile,
}) {
  final path = diff.path.isNotEmpty
      ? diff.path
      : (summaryFile?.path ?? diff.display);
  final placeholder = placeholderNoteOfKind(diff.kind);
  if (placeholder != null) {
    return FileChange(
      path: path,
      created: false,
      hunks: <EditHunk>[
        EditHunk(
          index: 1,
          lines: <CodeDiffLine>[
            CodeDiffLine(CodeDiffLineType.ctx, placeholder, note: true),
          ],
        ),
      ],
      added: summaryFile?.added ?? 0,
      removed: summaryFile?.deleted ?? 0,
    );
  }
  final hunks = <EditHunk>[];
  var added = 0;
  var removed = 0;
  for (var i = 0; i < diff.hunks.length; i++) {
    final lines = codeDiffLinesOfHunk(diff.hunks[i]);
    for (final line in lines) {
      if (line.type == CodeDiffLineType.add) {
        added++;
      } else if (line.type == CodeDiffLineType.del) {
        removed++;
      }
    }
    hunks.add(EditHunk(index: i + 1, lines: lines));
  }
  if (diff.coarse && hunks.isNotEmpty) {
    hunks.first.lines.insert(
      0,
      CodeDiffLine(CodeDiffLineType.ctx, L10n.tr('ui-misc.s26'), note: true),
    );
  }
  if (hunks.isEmpty) {
    // 文本差异却没有任何 hunk：仍然给一句说明，不能画成空块。
    hunks.add(
      EditHunk(
        index: 1,
        lines: <CodeDiffLine>[
          CodeDiffLine(
            CodeDiffLineType.ctx,
            L10n.tr('ui-misc.s27'),
            note: true,
          ),
        ],
      ),
    );
  }
  return FileChange(
    path: path,
    created: _isCreated(diff),
    hunks: hunks,
    added: added,
    removed: removed,
  );
}

/// 三类不可比较的 kind → 占位文案；text 返回 null。
String? placeholderNoteOfKind(WorkspaceDiffKind kind) => switch (kind) {
  WorkspaceDiffKind.text => null,
  WorkspaceDiffKind.binary => workspaceBinaryNote,
  WorkspaceDiffKind.oversized => workspaceOversizedNote,
  WorkspaceDiffKind.unknown => workspaceUnknownNote,
};

bool _isCreated(WorkspaceChangeDiff diff) {
  final before = diff.before;
  final after = diff.after;
  return (before == null || before.isEmpty) && (after?.isNotEmpty ?? false);
}

/// 把桥的 hunk 行（自带上缀）转成 UI 的 [CodeDiffLine]。
///
/// 行号分配：`+` 与空格行走新文件行号（newStart 递增），`-` 行走旧文件
/// 行号（oldStart 递增）；`\ No newline at end of file` 之类的反斜杠行不打
/// 行号、不推进计数，标成 note。
List<CodeDiffLine> codeDiffLinesOfHunk(DiffHunk hunk) {
  final out = <CodeDiffLine>[];
  var oldNo = hunk.oldStart;
  var newNo = hunk.newStart;
  for (final raw in hunk.lines) {
    if (raw.isEmpty) {
      out.add(CodeDiffLine(CodeDiffLineType.ctx, raw, lineNo: newNo));
      oldNo++;
      newNo++;
      continue;
    }
    final prefix = raw[0];
    final text = raw.length > 1 ? raw.substring(1) : '';
    switch (prefix) {
      case '+':
        out.add(CodeDiffLine(CodeDiffLineType.add, text, lineNo: newNo));
        newNo++;
      case '-':
        out.add(CodeDiffLine(CodeDiffLineType.del, text, lineNo: oldNo));
        oldNo++;
      case ' ':
        out.add(CodeDiffLine(CodeDiffLineType.ctx, text, lineNo: newNo));
        oldNo++;
        newNo++;
      case r'\':
        out.add(CodeDiffLine(CodeDiffLineType.ctx, raw, note: true));
      default:
        // 桥没给前缀时按上下文行处理，原文保留。
        out.add(CodeDiffLine(CodeDiffLineType.ctx, raw, lineNo: newNo));
        oldNo++;
        newNo++;
    }
  }
  return out;
}

/// 文件是否只有一行「不展示差异」的占位说明；是则返回该文案。
String? workspacePlaceholderOf(FileChange file) {
  if (file.hunks.length != 1) return null;
  final lines = file.hunks.first.lines;
  if (lines.length != 1 || !lines.first.note) return null;
  final text = lines.first.text;
  if (text == workspaceBinaryNote ||
      text == workspaceOversizedNote ||
      text == workspaceUnknownNote) {
    return text;
  }
  return null;
}

/// 文件是否带真实行号（桥投影的 text diff 才有）。
bool hasWorkspaceLineNumbers(FileChange file) {
  for (final hunk in file.hunks) {
    for (final line in hunk.lines) {
      if (line.lineNo != null) return true;
    }
  }
  return false;
}
