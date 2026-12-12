/// 插件管理 WS 帧族（16 个请求帧 + 进度推送）的客户端封装。
///
/// 协议事实来源（dsh-remote-bridge，只读）：
/// - `src/host/bridge/kernel-allowlist.ts:204-289`：16 个请求帧 → 内核
///   `pluginManager/*` 端点的唯一映射、必填载荷、以及三帧另起的应答 kind；
/// - `src/host/ws-kernel-frames.ts:96-100`：应答统一为
///   `{kind, data:{ok:true, value}|{ok:false, error:{code,message}}}`（+ `requestId`）；
/// - `src/host/ws-plugin-settings.ts`：`plugin-settings-mutate` 的 CAS 语义；
/// - `docs/project/API.md:1221-1244`：更新的两层结果与断线核实纪律。
///
/// 能力门控：整族需要 `plugin-management-v1`（API.md:920），
/// `plugin-update` 另需 `plugin-updates-v1`（API.md:921）。位缺席一律
/// [RequestException] `NOT_SUPPORTED` —— 能力位是运行期唯一开关。
///
/// 本文件不发 UI、不缓存业务状态；模型在 `plugin_models.dart` /
/// `plugin_catalog.dart`，进度追踪只有 [PluginUpdateProgress] 一个 ChangeNotifier。
library;

import '../design/l10n.dart';
import 'capabilities.dart';
import 'gateway.dart';
import 'plugin_catalog.dart';
import 'plugin_models.dart';
import 'plugin_progress.dart';

/// `plugin-update-state` 推送帧的 kind（ws-kernel-frames.ts:115）。
const String kPluginUpdateStateKind = 'plugin-update-state';

/// 16 个请求帧各自的应答 kind。
///
/// 桥侧 `KernelFrameCall.responseKind`（kernel-allowlist.ts:186-191）只给三帧另起
/// 名字（`plugin-inspection` / `plugin-install-result` / `plugin-update-result`），
/// 其余与请求同名。客户端按 kind 找回调，同名会让它认不出来（API.md:1319）。
const Map<String, String> kPluginFrameReplyKinds = <String, String>{
  'plugin-catalog': 'plugin-catalog',
  'plugin-inspect': 'plugin-inspection',
  'plugin-install': 'plugin-install-result',
  'plugin-install-status': 'plugin-install-status',
  'plugin-install-cancel': 'plugin-install-cancel',
  'plugin-detail': 'plugin-detail',
  'plugin-remove': 'plugin-remove',
  'plugin-update': 'plugin-update-result',
  'plugin-versions': 'plugin-versions',
  'plugin-registries': 'plugin-registries',
  'plugin-settings': 'plugin-settings',
  'plugin-settings-mutate': 'plugin-settings-mutate',
  'plugin-bundle-set-enabled': 'plugin-bundle-set-enabled',
  'plugin-entry-set-enabled': 'plugin-entry-set-enabled',
  'plugin-version-exemptions': 'plugin-version-exemptions',
  'plugin-version-exemption-set': 'plugin-version-exemption-set',
};

/// 插件帧的 `GatewayClient` 扩展：一个方法对应一个请求帧。
///
/// 所有方法先用能力位把关，再发帧、再容错解包；失败统一抛 [RequestException]：
/// - 能力位缺席 → `NOT_SUPPORTED`；
/// - 桥回 `{ok:false,error}` → 原错误码/文案；
/// - 应答缺载体 → `BAD_REPLY`；
/// - 帧超时 → `TIMEOUT`（更新帧会转成 [PluginResultPending]，见 `pluginUpdate`）。
extension PluginFrames on GatewayClient {
  /// 插件管理能力位（`plugin-management-v1`）是否在。
  bool get pluginManagementAvailable =>
      hasCapability(DsCapabilities.pluginManagement);

  /// 插件更新能力位（`plugin-updates-v1`）是否在。
  bool get pluginUpdatesAvailable =>
      hasCapability(DsCapabilities.pluginUpdates);

  /// 插件目录（`plugin-catalog` → `pluginManager/listBundles`）。
  ///
  /// 应答 value 是 `BundleInfo[]`（裸数组）。[refresh] 只是提示桥忽略缓存，
  /// 桥当前无参转发（kernel-allowlist.ts:205），多带一个键不影响语义。
  Future<PluginCatalog> pluginCatalog({bool refresh = false}) async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s183'));
    final data = await request('plugin-catalog', <String, dynamic>{
      if (refresh) 'refresh': true,
    });
    final value = _unwrapValue(data, 'plugin-catalog');
    if (value == null) {
      throw RequestException('BAD_REPLY', L10n.tr('bridge-feat.s184'));
    }
    return PluginCatalog.fromValue(value);
  }

  /// 解析一个插件 spec 而不安装（`plugin-inspect` → `pluginManager/inspect`）。
  ///
  /// inspect 可能带远端 URL、解析会出网，所以桥按 `settings.write` 放行
  /// （kernel-allowlist.ts:144-145）。
  Future<PluginInspection> pluginInspect(
    String spec, {
    Map<String, dynamic>? options,
  }) async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s56'));
    final target = _required(spec, L10n.tr('bridge-feat.s185'));
    final data = await request('plugin-inspect', <String, dynamic>{
      'spec': target,
      if (options != null && options.isNotEmpty) 'options': options,
    });
    return PluginInspection.fromJson(
      _asMap(_unwrapValue(data, 'plugin-inspect'), 'plugin-inspect'),
    );
  }

  /// 安装一个插件包（`plugin-install` → `pluginManager/installBundle`）。
  ///
  /// [installId] 会变成内核的 `options.requestId`（kernel-allowlist.ts:212-226），
  /// 后续 [pluginInstallStatus] / [pluginInstallCancel] 必须带同一个 id；
  /// 不传则由内核自铸，此时 [PluginInstallResult.installId] 可能为 null。
  Future<PluginInstallResult> pluginInstall(
    String spec, {
    String? installId,
    Map<String, dynamic>? options,
  }) async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s57'));
    final target = _required(spec, L10n.tr('bridge-feat.s185'));
    final id = _optional(installId);
    final data = await request('plugin-install', <String, dynamic>{
      'spec': target,
      'installId': ?id,
      if (options != null && options.isNotEmpty) 'options': options,
    });
    final map = _asMap(_unwrapValue(data, 'plugin-install'), 'plugin-install');
    return PluginInstallResult.fromJson(map, installId: id);
  }

  /// 查一次安装的进度（`plugin-install-status` → `pluginManager/waitForInstall`）。
  ///
  /// 返回 null 表示内核没有这次安装的记录。注意它只覆盖**安装子任务**，
  /// 不代表整个更新/回滚结束（API.md:1238）。
  Future<ChangeResult?> pluginInstallStatus(String installId) async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s59'));
    final id = _required(installId, L10n.tr('bridge-feat.s186'));
    final data = await request('plugin-install-status', <String, dynamic>{
      'installId': id,
    });
    final map = _mapOrNull(_unwrapValue(data, 'plugin-install-status'));
    return map == null ? null : ChangeResult.fromJson(map);
  }

  /// 取消一次安装（`plugin-install-cancel` → `pluginManager/cancelInstall`）。
  ///
  /// 回包 `{status:'cancelled'|'too-late'|'not-running'}`（API.md:1215）。
  Future<PluginInstallCancellation> pluginInstallCancel(
    String installId,
  ) async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s61'));
    final id = _required(installId, L10n.tr('bridge-feat.s186'));
    final data = await request('plugin-install-cancel', <String, dynamic>{
      'installId': id,
    });
    return PluginInstallCancellation.fromJson(
      _asMap(
        _unwrapValue(data, 'plugin-install-cancel'),
        'plugin-install-cancel',
      ),
    );
  }

  /// 读插件包的说明文档（`plugin-detail` → `pluginManager/readBundleDetail`）。
  ///
  /// 内核 `readBundleDetail(name, language, options?)` 的 `language` 是必填
  /// BCP47；缺省会退回内核默认。
  Future<PluginBundleDetail> pluginDetail(
    String name, {
    String language = 'zh-CN',
    Map<String, dynamic>? options,
  }) async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s48'));
    final target = _required(name, L10n.tr('bridge-feat.s187'));
    final data = await request('plugin-detail', <String, dynamic>{
      'name': target,
      'language': language,
      if (options != null && options.isNotEmpty) 'options': options,
    });
    return PluginBundleDetail.fromJson(
      _asMap(_unwrapValue(data, 'plugin-detail'), 'plugin-detail'),
    );
  }

  /// 卸载插件包（`plugin-remove` → `pluginManager/removeBundle`）。
  Future<ChangeResult> pluginRemove(String name) async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s64'));
    final target = _required(name, L10n.tr('bridge-feat.s187'));
    final data = await request('plugin-remove', <String, dynamic>{
      'name': target,
    });
    return ChangeResult.fromJson(
      _asMap(_unwrapValue(data, 'plugin-remove'), 'plugin-remove'),
    );
  }

  /// 更新插件包（`plugin-update` → `pluginManager/updateBundle`）。
  ///
  /// 应答 kind 是 `plugin-update-result`（不是同名），值见 [PluginUpdateResult]。
  ///
  /// **多层结果**：外层 `{from,to,step,result,restore?}`，内层
  /// `result` / `restore` 是 [ChangeResult]；[PluginUpdateResult.restoreFailed]
  /// 为真表示旧版本也被删了，必须显式提示。
  ///
  /// **断线/超时**：桥没有专门的核实帧（API.md:1235-1244），这里抛
  /// [PluginResultPending]（`PLUGIN_RESULT_PENDING`）——结果既不当成功也不当失败，
  /// 调用方须重拉 [pluginCatalog] 核实，**不得自动重发**。
  ///
  /// 传入 [progress] 时，进度帧会被喂给追踪器（同一 requestId 才收）。
  ///
  /// 已知网关限制：`GatewayClient._onFrame` 未单列 `plugin-update-state`，推送会
  /// 先一步结算在途的 `plugin-update` 请求（gateway.dart 的 default 分支），
  /// 真正的 `plugin-update-result` 随后被丢弃。因此这里把「进度形状的应答」
  /// 判成结果待核实，而不是硬解析成 [PluginUpdateResult]。
  Future<PluginUpdateResult> pluginUpdate({
    required String name,
    required String version,
    Map<String, dynamic>? options,
    PluginUpdateProgress? progress,
  }) async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s66'));
    _requirePluginUpdates(this, L10n.tr('bridge-feat.s66'));
    final target = _required(name, L10n.tr('bridge-feat.s187'));
    final next = _required(version, L10n.tr('bridge-feat.s188'));
    Map<String, dynamic> data;
    try {
      data = await request('plugin-update', <String, dynamic>{
        'name': target,
        'version': next,
        if (options != null && options.isNotEmpty) 'options': options,
      });
    } on RequestException catch (error) {
      if (error.code == 'TIMEOUT') {
        throw PluginResultPending(
          name: target,
          version: next,
          detail: error.message,
        ).toException();
      }
      rethrow;
    }
    if (_looksLikeUpdateProgress(data)) {
      progress?.onProgressFrame(data);
      throw PluginResultPending(
        name: target,
        version: next,
        detail: L10n.tr('bridge-feat.s189'),
      ).toException();
    }
    return PluginUpdateResult.fromJson(
      _asMap(_unwrapValue(data, 'plugin-update'), 'plugin-update'),
    );
  }

  /// 列某个包已发布的版本（`plugin-versions` → `pluginManager/listVersions`）。
  ///
  /// 应答是 listed | refused 联合，见 [PluginVersionList]。
  Future<PluginVersionList> pluginVersions(
    String name, {
    Map<String, dynamic>? options,
  }) async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s68'));
    final target = _required(name, L10n.tr('bridge-feat.s187'));
    final data = await request('plugin-versions', <String, dynamic>{
      'name': target,
      if (options != null && options.isNotEmpty) 'options': options,
    });
    return PluginVersionList.fromJson(
      _asMap(_unwrapValue(data, 'plugin-versions'), 'plugin-versions'),
    );
  }

  /// 列已配置的插件源（`plugin-registries` → `pluginManager/registries`）。
  Future<PluginRegistriesConfig> pluginRegistries() async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s69'));
    final data = await request('plugin-registries', const <String, dynamic>{});
    return PluginRegistriesConfig.fromJson(
      _asMap(_unwrapValue(data, 'plugin-registries'), 'plugin-registries'),
    );
  }

  /// 开关一个插件包（`plugin-settings` → `pluginManager/setBundleEnabled`）。
  ///
  /// 与 [pluginBundleSetEnabled] 同义：桥把旧帧 `plugin-settings` 也接到
  /// `setBundleEnabled`（kernel-allowlist.ts:255）。**会触发该 bundle 的 reload**。
  Future<ChangeResult> pluginSettings(String name, bool enabled) async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s190'));
    final target = _required(name, L10n.tr('bridge-feat.s187'));
    final data = await request('plugin-settings', <String, dynamic>{
      'name': target,
      'enabled': enabled,
    });
    return ChangeResult.fromJson(
      _asMap(_unwrapValue(data, 'plugin-settings'), 'plugin-settings'),
    );
  }

  /// 改插件设置命名空间（`plugin-settings-mutate`）。
  ///
  /// `expectedRevision` 是必填的非负安全整数（CAS，缺省即拒），[ops] 1–100 条
  /// （API.md:1218）。返回写入后的命名空间条目（形状由内核 settings 服务定义，
  /// 原样保留）；命名空间写入服务缺失时桥回 `PLUGIN_SETTINGS_UNAVAILABLE`。
  Future<Map<String, dynamic>> pluginSettingsMutate({
    required String ns,
    required int expectedRevision,
    required List<PluginSettingsOp> ops,
  }) async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s191'));
    final namespace = _required(ns, L10n.tr('bridge-feat.s192'));
    if (expectedRevision < 0) {
      throw RequestException('BAD_REQUEST', L10n.tr('bridge-feat.s193'));
    }
    if (ops.isEmpty || ops.length > 100) {
      throw RequestException('BAD_REQUEST', L10n.tr('bridge-feat.s194'));
    }
    final data = await request('plugin-settings-mutate', <String, dynamic>{
      'ns': namespace,
      'expectedRevision': expectedRevision,
      'ops': <Map<String, dynamic>>[for (final op in ops) op.toJson()],
    });
    return _asMap(
      _unwrapValue(data, 'plugin-settings-mutate'),
      'plugin-settings-mutate',
    );
  }

  /// 开关一个插件包（`plugin-bundle-set-enabled`，与网关同名的新帧）。
  Future<ChangeResult> pluginBundleSetEnabled(String name, bool enabled) async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s190'));
    final target = _required(name, L10n.tr('bridge-feat.s187'));
    final data = await request('plugin-bundle-set-enabled', <String, dynamic>{
      'name': target,
      'enabled': enabled,
    });
    return ChangeResult.fromJson(
      _asMap(
        _unwrapValue(data, 'plugin-bundle-set-enabled'),
        'plugin-bundle-set-enabled',
      ),
    );
  }

  /// 开关单个插件条目（`plugin-entry-set-enabled` → `setPluginEnabled`）。
  Future<ChangeResult> pluginEntrySetEnabled(String id, bool enabled) async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s195'));
    final target = _required(id, L10n.tr('bridge-feat.s196'));
    final data = await request('plugin-entry-set-enabled', <String, dynamic>{
      'id': target,
      'enabled': enabled,
    });
    return ChangeResult.fromJson(
      _asMap(
        _unwrapValue(data, 'plugin-entry-set-enabled'),
        'plugin-entry-set-enabled',
      ),
    );
  }

  /// 列版本豁免（`plugin-version-exemptions`，无参）。
  Future<PluginVersionExemptions> pluginVersionExemptions() async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s197'));
    final data = await request(
      'plugin-version-exemptions',
      const <String, dynamic>{},
    );
    return PluginVersionExemptions.fromJson(
      _asMap(
        _unwrapValue(data, 'plugin-version-exemptions'),
        'plugin-version-exemptions',
      ),
    );
  }

  /// 设一条版本豁免（`plugin-version-exemption-set`）。
  ///
  /// [acceptRisk] 只在用户明确确认风险时传 true（内核据此放行不兼容版本）。
  Future<ChangeResult> pluginVersionExemptionSet({
    required String packageVersion,
    required String runtimeVersion,
    required bool enabled,
    bool acceptRisk = false,
  }) async {
    _requirePluginManagement(this, L10n.tr('bridge-feat.s198'));
    final package = _required(packageVersion, L10n.tr('bridge-feat.s199'));
    final runtime = _required(runtimeVersion, L10n.tr('bridge-feat.s200'));
    final data = await request(
      'plugin-version-exemption-set',
      <String, dynamic>{
        'packageVersion': package,
        'runtimeVersion': runtime,
        'enabled': enabled,
        if (acceptRisk) 'acceptRisk': true,
      },
    );
    return ChangeResult.fromJson(
      _asMap(
        _unwrapValue(data, 'plugin-version-exemption-set'),
        'plugin-version-exemption-set',
      ),
    );
  }
}

// ── 门控 / 解包 / 校验小工具 ──

void _requirePluginManagement(GatewayClient gateway, String action) {
  if (!gateway.hasCapability(DsCapabilities.pluginManagement)) {
    throw RequestException(
      'NOT_SUPPORTED',
      L10n.tr('bridge-feat.s201', {
        'capability': DsCapabilities.pluginManagement,
        'action': action,
      }),
    );
  }
}

void _requirePluginUpdates(GatewayClient gateway, String action) {
  if (!gateway.hasCapability(DsCapabilities.pluginUpdates)) {
    throw RequestException(
      'NOT_SUPPORTED',
      L10n.tr('bridge-feat.s202', {
        'capability': DsCapabilities.pluginUpdates,
        'action': action,
      }),
    );
  }
}

/// 解包统一应答信封（ws-kernel-frames.ts:96-100）。
///
/// 桥固定 `{ok, value|error}`；这里同时容忍上游网关的 `{result: …}`、
/// `{value: …}` 与「裸对象」三种历史形状，避免绑死一层。
Object? _unwrapValue(Map<String, dynamic> data, String frame) {
  final ok = data['ok'];
  if (ok == false) {
    final error = _mapOrNull(data['error']);
    final code = _text(error?['code']);
    final message = _text(error?['message']);
    if (code == 'NOT_IMPLEMENTED') {
      throw RequestException(
        code,
        message.isEmpty
            ? L10n.tr('bridge-feat.s203', {'frame': frame})
            : message,
      );
    }
    throw RequestException(
      code.isEmpty ? 'PLUGIN_FRAME_FAILED' : code,
      message.isEmpty ? L10n.tr('bridge-feat.s204', {'frame': frame}) : message,
    );
  }
  if (ok == true) return data['value'];
  if (data.containsKey('result')) return data['result'];
  if (data.containsKey('value')) return data['value'];
  return data;
}

/// 更新进度的形状：只有 `{requestId, step}`，没有 `ok` / `value` / `result` / `from`。
bool _looksLikeUpdateProgress(Map<String, dynamic> data) =>
    data['step'] is String &&
    data['ok'] == null &&
    data['result'] == null &&
    data['value'] == null &&
    data['from'] == null;

Map<String, dynamic>? _mapOrNull(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

Map<String, dynamic> _asMap(Object? value, String frame) {
  final map = _mapOrNull(value);
  if (map == null) {
    throw RequestException(
      'BAD_REPLY',
      L10n.tr('bridge-feat.s205', {'frame': frame}),
    );
  }
  return map;
}

String _text(Object? value) => value is String ? value.trim() : '';

String _required(String value, String label) {
  final text = value.trim();
  if (text.isEmpty) {
    throw RequestException(
      'BAD_REQUEST',
      L10n.tr('bridge-feat.s206', {'label': label}),
    );
  }
  return text;
}

String? _optional(String? value) {
  final text = value?.trim() ?? '';
  return text.isEmpty ? null : text;
}
