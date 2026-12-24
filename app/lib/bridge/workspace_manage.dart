/// 工作区写操作（`workspace-create` / `workspace-update` / `workspace-delete` 帧）。
///
/// 协议事实来源：bridge `src/host/ws-sessions.ts`（handleWorkspaceCreate /
/// handleWorkspaceUpdate / handleWorkspaceDelete）与 `docs/project/API.md`。
///
/// 为什么单独一个文件：`app/lib/bridge/gateway_rest.dart` 头注释记着早期口径
/// 「写操作走 REST，不走 workspace-create 帧（那帧要宿主绝对路径）」——
/// 那条理由对 create 仍成立，但 **update / delete 没有这个限制**，而且
/// REST 那条路在移动端要多带一次 token 与状态码映射。桥 v2.x 已把
/// `workspace-manage-v1` 能力位补齐，这里补上 WS 直连：
///
/// - create：幂等（已归属同一目录时 `created:false` 回既有工作区），但仍要求
///   **宿主绝对路径**；能力位 `workspace-manage-v1` + `chat.write`。
/// - update：改名；工作区不可见 → 404 `WORKSPACE_NOT_FOUND`，名字空 → 400
///   `WORKSPACE_TITLE_INVALID`，改名后落到已登记根外 → 403 `WORKSPACE_OUTSIDE_ROOT`。
/// - delete：只注销工作区，**不动磁盘目录**（与 REST 完全一致）。
library;

import '../design/l10n.dart';
import 'gateway.dart';
import 'models.dart';

/// 工作区管理能力位（bridge `src/host/capabilities.ts`，ws-sessions.ts 注释）。
const String workspaceManageCapability = 'workspace-manage-v1';

/// `workspace-create` 的结果。`created:false` = 该目录已有工作区（幂等命中）。
class WorkspaceCreateResult {
  const WorkspaceCreateResult({required this.workspace, required this.created});

  final DshWorkspace workspace;

  /// true = 本次真新建；false = 已存在（同一 rootId + path）。
  final bool created;

  factory WorkspaceCreateResult.fromJson(Map<String, dynamic> j) {
    final workspace = j['workspace'];
    if (workspace is! Map) {
      throw RequestException('BAD_REPLY', L10n.tr('bridge-core.s61'));
    }
    return WorkspaceCreateResult(
      workspace: DshWorkspace.fromJson(Map<String, dynamic>.from(workspace)),
      created: j['created'] == true,
    );
  }
}

extension WorkspaceManageFrames on GatewayClient {
  /// 新建（或幂等命中）工作区。
  ///
  /// [rootId] + [path]（根内相对路径）是 3.0 起的主路径：桥按 id 选根、逐段
  /// realpath 复核防逃逸。不传 [rootId] 时 [path] 按宿主绝对路径处理（老桥兼容）。
  Future<WorkspaceCreateResult> createWorkspace(String path, {String? rootId}) async {
    _requireWorkspaceManage(L10n.tr('bridge-core.s62'));
    final body = <String, dynamic>{'path': path};
    if (rootId != null) body['rootId'] = rootId;
    final r = await request('workspace-create', body);
    return WorkspaceCreateResult.fromJson(r);
  }

  /// 工作区改名，**只走帧**，失败就抛（不回落 REST）。
  ///
  /// 与 `gateway_api.dart` 的 `renameWorkspace` 分工：那条是「帧优先 + REST 兜底」
  /// 的老路径，调用方是手机会话标题的自动改名，**失败不阻断**；这里给设置页用，
  /// 用户明确点了「保存」，失败必须让他看见，静默回落 REST 会把真实原因吞掉。
  /// 两个同名方法会让 Dart 报 `ambiguous_extension_member_access`，所以这里改名。
  ///
  /// 空名 / 全空白由桥拒（400 `WORKSPACE_TITLE_INVALID`）。
  Future<DshWorkspace> renameWorkspaceStrict(
    String workspaceId,
    String name,
  ) async {
    _requireWorkspaceManage(L10n.tr('bridge-core.s63'));
    final r = await request('workspace-update', {
      'workspaceId': workspaceId,
      'name': name,
    });
    final workspace = r['workspace'];
    if (workspace is! Map) {
      throw RequestException('BAD_REPLY', L10n.tr('bridge-core.s64'));
    }
    return DshWorkspace.fromJson(Map<String, dynamic>.from(workspace));
  }

  /// 注销工作区（**不动磁盘目录**）。返回被注销的 id。
  Future<String> deleteWorkspace(String workspaceId) async {
    _requireWorkspaceManage(L10n.tr('bridge-core.s65'));
    final r = await request('workspace-delete', {'workspaceId': workspaceId});
    final id = r['workspaceId'];
    if (id is! String || id.isEmpty) {
      throw RequestException('BAD_REPLY', L10n.tr('bridge-core.s66'));
    }
    return id;
  }

  /// 能力位缺席时明确报「不支持」，而不是发出去等一个 `error` 帧。
  ///
  /// 老桥没有 `workspace-update` / `workspace-delete` 这两个帧：直接发会被
  /// 当未知帧静默丢弃（`ws-handler.ts` 的 default 分支只回 error 帧，但
  /// 丢弃与报错取决于版本），UI 会一直转圈。这里先判能力位。
  void _requireWorkspaceManage(String feature) {
    if (!hasCapability(workspaceManageCapability)) {
      throw RequestException(
        'NOT_SUPPORTED',
        L10n.tr('bridge-core.s67', {'feature': feature}),
      );
    }
  }
}
