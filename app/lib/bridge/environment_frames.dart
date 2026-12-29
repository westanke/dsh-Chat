/// 0.4.0 工作区多目录环境帧消费（`workspace-environments-v1`）。
///
/// 桥侧三帧：`environment-view` / `environment-set` / `environment-check`，
/// 统一 `{ok:true, value}` / `{ok:false, error:{code,message}}` 信封。
/// 不新增 REST 路径；桥对 `environment-set` 的每个目录做授权根校验，
/// 越界回 `WORKSPACE_OUTSIDE_ROOT`（403）且内核不收到请求。
library;

import 'gateway.dart';

/// 环境的一条目录资源（主目录排第一）。
class DsEnvironmentResource {
  const DsEnvironmentResource({required this.kind, required this.path});

  final String kind;
  final String path;

  factory DsEnvironmentResource.fromJson(Object? raw) {
    final map = raw is Map ? raw : const <Object?, Object?>{};
    return DsEnvironmentResource(
      kind: map['kind'] is String ? map['kind'] as String : 'dir',
      path: map['path'] is String ? map['path'] as String : '',
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{'kind': kind, 'path': path};
}

/// 一个已保存环境。
class DsWorkspaceEnvironment {
  const DsWorkspaceEnvironment({
    required this.environmentId,
    required this.resources,
    this.createdAt,
    this.updatedAt,
  });

  final String environmentId;
  final List<DsEnvironmentResource> resources;
  final String? createdAt;
  final String? updatedAt;

  String? get mainDirectory => resources.isEmpty ? null : resources.first.path;

  factory DsWorkspaceEnvironment.fromJson(Object? raw) {
    final map = raw is Map ? raw : const <Object?, Object?>{};
    final items = map['resources'] is List ? map['resources'] as List : const <Object?>[];
    return DsWorkspaceEnvironment(
      environmentId: map['environmentId'] is String ? map['environmentId'] as String : '',
      resources: items.map(DsEnvironmentResource.fromJson).toList(growable: false),
      createdAt: map['createdAt'] is String ? map['createdAt'] as String : null,
      updatedAt: map['updatedAt'] is String ? map['updatedAt'] as String : null,
    );
  }
}

/// `environment-view` 应答：默认环境 id + 环境列表。
class DsEnvironmentView {
  const DsEnvironmentView({this.defaultEnvironmentId, this.environments = const []});

  final String? defaultEnvironmentId;
  final List<DsWorkspaceEnvironment> environments;

  factory DsEnvironmentView.fromValue(Object? value) {
    final map = value is Map ? value : const <Object?, Object?>{};
    final items = map['environments'] is List ? map['environments'] as List : const <Object?>[];
    return DsEnvironmentView(
      defaultEnvironmentId: map['defaultEnvironmentId'] is String
          ? map['defaultEnvironmentId'] as String
          : null,
      environments: items.map(DsWorkspaceEnvironment.fromJson).toList(growable: false),
    );
  }
}

/// 环境帧门面：能力位 + 帧词表双重门控，旧桥一律安全降级。
class DsEnvironmentFrames {
  DsEnvironmentFrames(this.gateway);

  final GatewayClient gateway;

  bool get supported =>
      gateway.hasCapability('workspace-environments-v1') &&
      gateway.hasFrame('environment-view') &&
      gateway.hasFrame('environment-set') &&
      gateway.hasFrame('environment-check');

  /// 读取当前可见环境列表。
  Future<DsEnvironmentView> view() async {
    _requireSupported();
    final r = await gateway.request('environment-view', const <String, dynamic>{});
    return DsEnvironmentView.fromValue(_valueOf(r));
  }

  /// 完整替换一个环境的目录列表（主目录在前）；桥侧先校验授权根。
  Future<DsWorkspaceEnvironment> set(
    String environmentId,
    List<DsEnvironmentResource> resources,
  ) async {
    _requireSupported();
    if (environmentId.isEmpty || resources.isEmpty) {
      throw RequestException('MISSING_PARAMS', 'environment-set needs id and resources');
    }
    final r = await gateway.request('environment-set', <String, dynamic>{
      'environmentId': environmentId,
      'resources': resources.map((e) => e.toJson()).toList(),
    });
    return DsWorkspaceEnvironment.fromJson((_valueOf(r) as Map)['environment']);
  }

  /// 检查一批目录当前是否可用（只读，返回不可用列表）。
  Future<List<DsEnvironmentResource>> check(List<DsEnvironmentResource> resources) async {
    _requireSupported();
    final r = await gateway.request('environment-check', <String, dynamic>{
      'resources': resources.map((e) => e.toJson()).toList(),
    });
    final value = _valueOf(r);
    final unavailable = value is Map && value['unavailable'] is List
        ? value['unavailable'] as List
        : const <Object?>[];
    return unavailable.map(DsEnvironmentResource.fromJson).toList(growable: false);
  }

  void _requireSupported() {
    if (!supported) {
      throw RequestException('NOT_SUPPORTED', 'workspace-environments-v1 unavailable');
    }
  }

  static Object? _valueOf(Map<String, dynamic> reply) {
    if (reply['ok'] != true) {
      final error = reply['error'];
      final code = error is Map ? '${error['code'] ?? 'ENVIRONMENT_FAILED'}' : 'ENVIRONMENT_FAILED';
      final message = error is Map ? '${error['message'] ?? code}' : code;
      throw RequestException(code, message);
    }
    return reply['value'];
  }
}
