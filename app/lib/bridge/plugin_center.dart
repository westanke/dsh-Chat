/// 插件管理桥接层。
///
/// 优先走桥的专用帧（`plugin-management-v1`），没有时回落内核调用
/// `kernel-call-v1`。端点白名单见 dsh-remote-bridge
/// `src/host/bridge/kernel-allowlist.ts`：`pluginManager/*` 全套 +
/// `pluginMarket/*` 只读三端点。
///
/// **2026-12-11（#10）补齐安装主链**：`inspect` / `install` / `installStatus` /
/// `cancelInstall` / `remove` / `update` / `versions` / `registries` /
/// `setEntryEnabled`。这些方法**只走帧**——桥的内核端点路径对写操作要求
/// `settings.write` scope，而帧路径带的是同一套能力位，但多一层 payload 校验
/// （`requiredPayload`），错参在桥侧就被挡住，不必等内核报错。
/// 内核端参数是严格的 wire key（不是 App 内的字段名）：
/// - `readBundleDetail`：`{name, language}`，两个都是必填；
/// - `setBundleEnabled`：`{name, enabled}`；
/// - `listBundles`：无参数。
///
/// 这里只做「调用 + 容错解析 + 中文错误」，不缓存、不持有 UI 状态；
/// 面板每次需要最新数据时重新拉取。
library;

import 'gateway.dart';
import 'plugin_frames.dart';
import 'plugin_catalog.dart'
    show
        PluginInstallCancellation,
        PluginRegistriesConfig,
        PluginVersionExemptions,
        PluginVersionList;
import 'plugin_models.dart'
    show
        ChangeResult,
        PluginApplication,
        PluginInspection,
        PluginInstallResult,
        PluginUpdateResult;

part 'plugin_bundle.dart';

/// 插件管理门面：能力探测 + 三个内核端点 + 中文错误。
class PluginCenter {
  PluginCenter(
    GatewayClient gateway, {
    PluginKernelCall? kernelCall,
    this.kernelAvailableOverride,
  }) : _gateway = gateway,
       _kernelCall =
           kernelCall ??
           ((String endpoint, Map<String, dynamic>? args) =>
               gateway.kernelCall(endpoint, args: args));

  /// 门面持有的是同一台连接，UI 要顺手读主机版本（`host` 帧）时用它，
  /// 不必再往页面里传一个 gateway。
  GatewayClient get gateway => _gateway;

  static const listBundlesEndpoint = 'pluginManager/listBundles';
  static const readBundleDetailEndpoint = 'pluginManager/readBundleDetail';
  static const setBundleEnabledEndpoint = 'pluginManager/setBundleEnabled';

  final GatewayClient _gateway;
  final PluginKernelCall _kernelCall;

  /// 测试/上层强制指定能力状态；null 表示按连接能力位与端点目录实时判断。
  final bool? kernelAvailableOverride;

  /// 是否具备插件管理能力：`kernel-call-v1` 能力位 + 端点目录里有 listBundles。
  ///
  /// 面板先用它决定「加载」还是「当前连接不支持插件管理」占位；
  /// 端点目录在连接/重连后才会有值，所以这里每次实时读。
  bool get available {
    final forced = kernelAvailableOverride;
    if (forced != null) return forced;
    // 专用帧优先：`plugin-management-v1` 是桥为插件管理专设的能力位与帧族
    // （bridge `src/host/ws-plugin.ts`），比 `kernel-call-v1` + 端点目录更稳：
    // 端点目录要等连接/重连后才填充，冷启动第一屏常常还没有。
    if (_gateway.pluginManagementAvailable) return true;
    return _gateway.kernelCallsEnabled &&
        _gateway.kernelEndpoint(listBundlesEndpoint) != null;
  }

  /// 走专用帧（有 `plugin-management-v1`）；否则退回内核端点。
  bool get _viaFrames => _gateway.pluginManagementAvailable;

  Future<List<PluginBundle>> listPlugins() async {
    _ensureAvailable();
    if (_viaFrames) return _listPluginsViaFrames();
    final result = await _invoke(listBundlesEndpoint, null);
    if (!result.ok) throw _failure(result, '读取插件列表');
    final raw = _pluginArray(result.value);
    if (raw == null) {
      throw RequestException('BAD_REPLY', '插件列表应答格式不正确：缺少 bundles/items 数组');
    }
    final bundles = <PluginBundle>[];
    for (final item in raw) {
      final map = _mapValue(item);
      if (map == null) continue;
      final bundle = PluginBundle.fromJson(map);
      if (bundle.id.isNotEmpty) bundles.add(bundle);
    }
    if (raw.isNotEmpty && bundles.isEmpty) {
      throw RequestException('BAD_REPLY', '插件列表应答里没有可识别的插件');
    }
    return bundles;
  }

  /// 专用帧路径：`plugin-catalog` 的 bundles 就是内核 `BundleInfo[]` 原样透传
  /// （bridge `src/host/ws-plugin.ts`），所以直接喂给同一套 [PluginBundle.fromJson]，
  /// 不另造一份字段映射——两套解析器迟早对不齐。
  Future<List<PluginBundle>> _listPluginsViaFrames() async {
    final catalog = await _gateway.pluginCatalog();
    final bundles = <PluginBundle>[];
    for (final summary in catalog.bundles) {
      final bundle = PluginBundle.fromJson(summary.raw);
      if (bundle.id.isNotEmpty) bundles.add(bundle);
    }
    if (catalog.bundles.isNotEmpty && bundles.isEmpty) {
      throw RequestException('BAD_REPLY', '插件列表应答里没有可识别的插件');
    }
    return bundles;
  }

  /// 读取插件说明文档。`language` 是内核必填参数（BCP47），面板固定中文。
  Future<PluginDetail> pluginDetail(
    String id, {
    String language = 'zh-CN',
  }) async {
    _ensureAvailable();
    final name = id.trim();
    if (name.isEmpty) {
      throw RequestException('BAD_REQUEST', '插件标识为空，无法读取详情');
    }
    if (_viaFrames) {
      final detail = await _gateway.pluginDetail(name, language: language);
      return PluginDetail.fromJson(detail.raw);
    }
    final result = await _invoke(readBundleDetailEndpoint, <String, dynamic>{
      'name': name,
      'language': language,
    });
    if (!result.ok) throw _failure(result, '读取插件详情');
    if (result.value == null) {
      throw RequestException('BAD_REPLY', '插件详情应答为空');
    }
    return PluginDetail.fromJson(result.value);
  }

  /// 切换插件启用状态，返回操作后应展示的启用状态。
  ///
  /// 返回 `true` 表示插件现在处于启用（或已写入、重启后生效）状态。
  /// 主机明确拒绝、应用失败或取消时抛 [RequestException]（message 为中文）。
  Future<bool> setPluginEnabled(String id, bool enabled) async {
    _ensureAvailable();
    final name = id.trim();
    if (name.isEmpty) {
      throw RequestException('BAD_REQUEST', '插件标识为空，无法切换开关');
    }
    if (_viaFrames) {
      return _applyChange(
        name,
        enabled,
        await _gateway.pluginBundleSetEnabled(name, enabled),
      );
    }
    final result = await _invoke(setBundleEnabledEndpoint, <String, dynamic>{
      'name': name,
      'enabled': enabled,
    });
    if (!result.ok) throw _failure(result, enabled ? '启用插件' : '停用插件');

    if (result.value is bool) return result.value! as bool;
    final change = result.object;
    if (change == null) return enabled;

    final application = _stringValue(change['application']);
    final error = _mapValue(change['error']);
    if (application == 'failed' || error != null) {
      final detail = error == null
          ? ''
          : (_stringValue(error['diagnostic']).isNotEmpty
                ? _stringValue(error['diagnostic'])
                : _stringValue(error['code']));
      final reason = detail.isEmpty ? '' : '：$detail';
      throw RequestException('PLUGIN_APPLY_FAILED', '插件「$name」开关未生效$reason');
    }
    if (application == 'cancelled') {
      throw RequestException('PLUGIN_CANCELLED', '插件「$name」的开关操作被取消');
    }
    return _boolValue(change['enabled']) ?? enabled;
  }

  /// 安装前预检：解析包名/地址，看能不能装、装哪个版本。
  ///
  /// 内核 `inspect` 会出网（npm registry / Git），所以这一步**不是纯校验**。
  /// 返回 [PluginInspection]，用 `accepted` / `problemLabel` 判断结果。
  Future<PluginInspection> inspect(String spec) async {
    _ensureAvailable();
    final target = spec.trim();
    if (target.isEmpty) {
      throw RequestException('BAD_REQUEST', '请填写插件包名或地址');
    }
    try {
      return await _gateway.pluginInspect(target);
    } on RequestException catch (error) {
      throw _frameFailure(error, '解析插件');
    }
  }

  /// 安装一个插件包。
  ///
  /// [installId] 由调用方生成（建议 UUID），后续 [installStatus] /
  /// [cancelInstall] 必须带同一个 id；不传则由内核自铸，此时可能查不到进度。
  Future<PluginInstallResult> install(
    String spec, {
    String? installId,
  }) async {
    _ensureAvailable();
    final target = spec.trim();
    if (target.isEmpty) {
      throw RequestException('BAD_REQUEST', '请填写插件包名或地址');
    }
    try {
      return await _gateway.pluginInstall(target, installId: installId);
    } on RequestException catch (error) {
      throw _frameFailure(error, '安装插件');
    }
  }

  /// 查一次安装的进度。返回 null 表示内核没有这次安装的记录。
  ///
  /// 注意它只覆盖**安装子任务**，不代表整个更新/回滚结束。
  Future<ChangeResult?> installStatus(String installId) async {
    _ensureAvailable();
    final id = installId.trim();
    if (id.isEmpty) {
      throw RequestException('BAD_REQUEST', '安装 id 为空，无法查询进度');
    }
    try {
      return await _gateway.pluginInstallStatus(id);
    } on RequestException catch (error) {
      throw _frameFailure(error, '查询安装进度');
    }
  }

  /// 取消一次安装。回包可能是 `cancelled` / `too-late` / `not-running`。
  Future<PluginInstallCancellation> cancelInstall(String installId) async {
    _ensureAvailable();
    final id = installId.trim();
    if (id.isEmpty) {
      throw RequestException('BAD_REQUEST', '安装 id 为空，无法取消');
    }
    try {
      return await _gateway.pluginInstallCancel(id);
    } on RequestException catch (error) {
      throw _frameFailure(error, '取消安装');
    }
  }

  /// 卸载插件包。成功返回 [ChangeResult]，失败抛中文 [RequestException]。
  Future<ChangeResult> remove(String name) async {
    _ensureAvailable();
    final target = name.trim();
    if (target.isEmpty) {
      throw RequestException('BAD_REQUEST', '插件标识为空，无法卸载');
    }
    try {
      return _checkChange(target, '卸载', await _gateway.pluginRemove(target));
    } on RequestException catch (error) {
      throw _frameFailure(error, '卸载插件');
    }
  }

  /// 更新插件包到指定版本。
  ///
  /// 内核回的是多层结果（外层 from/to/step，内层 result/restore）。失败时
  /// 可能已经回滚到旧版本，也可能新旧都没了 —— 看
  /// [PluginUpdateResult.restoreFailed]，调用方必须显式提示。
  Future<PluginUpdateResult> update({
    required String name,
    required String version,
  }) async {
    _ensureAvailable();
    final target = name.trim();
    final next = version.trim();
    if (target.isEmpty || next.isEmpty) {
      throw RequestException('BAD_REQUEST', '插件标识与目标版本都不能为空');
    }
    try {
      return await _gateway.pluginUpdate(name: target, version: next);
    } on RequestException catch (error) {
      throw _frameFailure(error, '更新插件');
    }
  }

  /// 列某个包已发布的版本。返回 `listed` 为假时看 `problem` / `reason`。
  Future<PluginVersionList> versions(String name) async {
    _ensureAvailable();
    final target = name.trim();
    if (target.isEmpty) {
      throw RequestException('BAD_REQUEST', '插件标识为空，无法读取版本');
    }
    try {
      return await _gateway.pluginVersions(target);
    } on RequestException catch (error) {
      throw _frameFailure(error, '读取插件版本');
    }
  }

  /// 列已配置的插件源。
  Future<PluginRegistriesConfig> registries() async {
    _ensureAvailable();
    try {
      return await _gateway.pluginRegistries();
    } on RequestException catch (error) {
      throw _frameFailure(error, '读取插件源');
    }
  }

  /// 启用/停用**单个插件组件**（bundle 里的一个 entry，不是整包）。
  Future<ChangeResult> setEntryEnabled(String id, bool enabled) async {
    _ensureAvailable();
    final target = id.trim();
    if (target.isEmpty) {
      throw RequestException('BAD_REQUEST', '组件标识为空，无法切换开关');
    }
    try {
      return _checkChange(
        target,
        enabled ? '启用组件' : '停用组件',
        await _gateway.pluginEntrySetEnabled(target, enabled),
      );
    } on RequestException catch (error) {
      throw _frameFailure(error, enabled ? '启用组件' : '停用组件');
    }
  }

  /// 写操作结果的统一判据：`failed` / `cancelled` 抛错，其余（含
  /// `restart-required`）算成功。
  ChangeResult _checkChange(
    String name,
    String action,
    ChangeResult change,
  ) {
    if (change.application == PluginApplication.failed ||
        change.error != null) {
      final detail = change.error?.displayText ?? '';
      final reason = detail.isEmpty ? '' : '：$detail';
      throw RequestException('PLUGIN_APPLY_FAILED', '插件「$name」$action失败$reason');
    }
    if (change.application == PluginApplication.cancelled) {
      throw RequestException('PLUGIN_CANCELLED', '插件「$name」的$action操作被取消');
    }
    return change;
  }

  /// 帧路径的错误翻译。帧的错误码与内核端点不是同一套，这里统一成中文。
  RequestException _frameFailure(RequestException error, String action) {
    final reason = switch (error.code) {
      'PLUGIN_RESULT_PENDING' => '$action的结果无法确认，请刷新插件列表核实',
      'PLUGIN_APPLY_FAILED' => '$action失败',
      'NOT_SUPPORTED' => '当前连接不支持$action',
      'TIMEOUT' => '$action超时，请重试',
      'NOT_CONNECTED' => '连接已断开，无法$action',
      _ => '',
    };
    if (reason.isEmpty) return error;
    return RequestException(error.code, '$reason（${error.message}）');
  }

  void _ensureAvailable() {
    if (!available) {
      throw RequestException('NOT_SUPPORTED', '当前连接不支持插件管理');
    }
  }

  /// 把帧应答的 [ChangeResult] 翻译成与内核端点路径一致的返回值 / 异常。
  ///
  /// 两条路必须给面板同样的语义：`restart-required` 算成功（真机实测：宿主
  /// 下次启动才换包，但开关状态已经写下去了），`failed` / `cancelled` 抛错。
  bool _applyChange(String name, bool enabled, ChangeResult change) {
    if (change.application == PluginApplication.failed ||
        change.error != null) {
      final detail = change.error?.displayText ?? '';
      final reason = detail.isEmpty ? '' : '：$detail';
      throw RequestException('PLUGIN_APPLY_FAILED', '插件「$name」开关未生效$reason');
    }
    if (change.application == PluginApplication.cancelled) {
      throw RequestException('PLUGIN_CANCELLED', '插件「$name」的开关操作被取消');
    }
    return change.enabled ?? enabled;
  }

  Future<KernelCallResult> _invoke(
    String endpoint,
    Map<String, dynamic>? args,
  ) async {
    try {
      return await _kernelCall(endpoint, args);
    } on RequestException {
      rethrow;
    } catch (_) {
      throw RequestException('PLUGIN_CALL_FAILED', '插件管理请求失败，请检查连接后重试');
    }
  }

  RequestException _failure(KernelCallResult result, String action) {
    final code = result.code ?? 'KERNEL_FAILED';
    final detail = result.message?.trim() ?? '';
    final reason = switch (code) {
      'gateway/endpoint-unknown' ||
      'kernel/endpoint-unknown' ||
      'ENDPOINT_NOT_FOUND' => '当前主机的内核没有提供「$action」能力',
      'gateway/capability-missing' ||
      'CAPABILITY_MISSING' => '当前连接没有内核调用能力，无法$action',
      'gateway/arguments-invalid' ||
      'ARGS_INVALID' => '插件管理参数与主机版本不匹配，无法$action',
      'gateway/access-denied' ||
      'gateway/scope-denied' ||
      'PERMISSION_DENIED' => '当前主机没有授权$action',
      'gateway/timeout' || 'kernel/timeout' || 'TIMEOUT' => '$action超时，请重试',
      'NOT_CONNECTED' || 'gateway/not-connected' => '连接已断开，无法$action',
      _ => '',
    };
    if (reason.isNotEmpty) {
      return RequestException(
        code,
        detail.isEmpty ? reason : '$reason（$detail）',
      );
    }
    if (detail.isNotEmpty) {
      return RequestException(code, '插件管理失败：$detail');
    }
    return RequestException(code, '插件管理失败（$code）');
  }

  /// 列版本豁免（内核 `listVersionExemptions`）。
  ///
  /// 豁免 = 「明知版本不兼容，仍然允许它在当前运行时上跑」。内核把不合规的记录
  /// 放进 `warnings` 而不是整体报错，这里原样透传给界面展示。
  Future<PluginVersionExemptions> versionExemptions() async {
    // 能力位与帧的守门都在 `pluginVersionExemptions` 里（`plugin_frames.dart`）。
    return _gateway.pluginVersionExemptions();
  }

  /// 授予或撤销一条版本豁免。
  ///
  /// [acceptRisk] 在**授予**时必须是 true——内核用它证明用户已确认「可能崩溃与
  /// 数据丢失」；撤销不需要。界面上这个参数只能来自一次显式勾选，不能默认带上。
  Future<ChangeResult> setVersionExemption({
    required String packageVersion,
    required String runtimeVersion,
    required bool enabled,
    bool acceptRisk = false,
  }) async {
    if (enabled && !acceptRisk) {
      // 提前拦下：让内核回 NOT_ACCEPTED 再去解释，用户会以为是自己点错了。
      throw RequestException(
        'RISK_NOT_ACCEPTED',
        '授予豁免需要先确认风险（可能崩溃与数据丢失）',
      );
    }
    final ChangeResult change;
    try {
      change = await _gateway.pluginVersionExemptionSet(
        packageVersion: packageVersion,
        runtimeVersion: runtimeVersion,
        enabled: enabled,
        acceptRisk: acceptRisk,
      );
    } on RequestException catch (e) {
      // 内核会把**真实的运行时版本**写在报错里（「this application runs DSH X」）。
      // 客户端此前从 `host` 帧取版本，而桥把它填成了桥自己的版本
      // （`ws-host.ts:49` 的 `dshVersion: PLUGIN_VERSION`），于是授予必然被拒、
      // 用户也无从知道该填什么。这里把真实版本提出来交给界面纠正。
      final actual = runtimeVersionFromKernelError(e.message);
      if (actual == null) rethrow;
      throw RequestException(
        'RUNTIME_VERSION_MISMATCH',
        '运行时版本不对：应该是 $actual',
        actualRuntimeVersion: actual,
      );
    }
    try {
      _checkChange(packageVersion, enabled ? '授予豁免' : '撤销豁免', change);
    } on RequestException catch (e) {
      // 内核拒绝时桥不一定抛异常，而是把内核错误包成 ChangeResult.error，
      // `_checkChange` 再译成 PLUGIN_APPLY_FAILED 的中文消息。所以两个分支都要认。
      final actual = runtimeVersionFromKernelError(e.message);
      if (actual == null) rethrow;
      throw RequestException(
        'RUNTIME_VERSION_MISMATCH',
        '运行时版本不对：应该是 $actual',
        actualRuntimeVersion: actual,
      );
    }
    return change;
  }

  /// 从内核的拒绝文案里抠出真实运行时版本。
  ///
  /// 内核原文（`dsh-app-boot` 的 `setProfileVersionExemption`）：
  /// `Cannot approve DSH 2.27.0: this application runs DSH 0.2.2-rc.5. Use --dsh-version 0.2.2-rc.5.`
  /// 这里认「this application runs DSH <版本>」，认不到返回 null（别猜，猜错更糟）。
  static String? runtimeVersionFromKernelError(String message) {
    final match = RegExp(
      // 贪婪匹配到空白或句末：非贪婪会被版本号里的第一个「.」截断（只抠出 "0"）。
      // 末尾的「.」是句号不是版本号：先把句点排除在字符集外，避免抠出 "0.2.2-rc.5."。
      r'this application runs DSH\s+([0-9][0-9A-Za-z\-+]*(?:\.[0-9][0-9A-Za-z\-+]*)*)',
    ).firstMatch(message);
    return match?.group(1);
  }

  /// 内核列表应答可以是裸数组，也可以是 `{bundles|items|plugins|data: [...]}`。
  List<Object?>? _pluginArray(Object? value, [int depth = 0]) {
    if (value is List) return value;
    if (value is Map && depth < 2) {
      for (final key in const <String>['bundles', 'items', 'plugins', 'data']) {
        final inner = value[key];
        if (inner is List) return inner;
        if (inner is Map) {
          final nested = _pluginArray(inner, depth + 1);
          if (nested != null) return nested;
        }
      }
    }
    return null;
  }
}
