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

import '../design/l10n.dart';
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
    if (_gateway.kernelCallsEnabled &&
        _gateway.kernelEndpoint(listBundlesEndpoint) != null) {
      return true;
    }
    // 桥 3.0.x 已删除 `GET /api/v1/settings/plugins`；没有帧/端点目录就不宣称可用。
    return false;
  }

  /// 走专用帧（有 `plugin-management-v1`）；否则退回内核端点。
  bool get _viaFrames => _gateway.pluginManagementAvailable;

  /// 内核端点这条路是否真的能调（测试可强制）。
  bool get _kernelCanCall =>
      kernelAvailableOverride ??
      (_gateway.kernelCallsEnabled &&
          _gateway.kernelEndpoint(listBundlesEndpoint) != null);

  Future<List<PluginBundle>> listPlugins() async {
    _ensureAvailable();
    if (_viaFrames) return _listPluginsViaFrames();
    if (!_kernelCanCall) {
      throw RequestException('NOT_SUPPORTED', L10n.tr('bridge-feat.s80'));
    }
    final result = await _invoke(listBundlesEndpoint, null);
    if (!result.ok) throw _failure(result, L10n.tr('bridge-feat.s44'));
    final raw = _pluginArray(result.value);
    if (raw == null) {
      throw RequestException('BAD_REPLY', L10n.tr('bridge-feat.s45'));
    }
    final bundles = <PluginBundle>[];
    for (final item in raw) {
      final map = _mapValue(item);
      if (map == null) continue;
      final bundle = PluginBundle.fromJson(map);
      if (bundle.id.isNotEmpty) bundles.add(bundle);
    }
    if (raw.isNotEmpty && bundles.isEmpty) {
      throw RequestException('BAD_REPLY', L10n.tr('bridge-feat.s46'));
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
      throw RequestException('BAD_REPLY', L10n.tr('bridge-feat.s46'));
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
      throw RequestException('BAD_REQUEST', L10n.tr('bridge-feat.s47'));
    }
    if (_viaFrames) {
      final detail = await _gateway.pluginDetail(name, language: language);
      return PluginDetail.fromJson(detail.raw);
    }
    final result = await _invoke(readBundleDetailEndpoint, <String, dynamic>{
      'name': name,
      'language': language,
    });
    if (!result.ok) throw _failure(result, L10n.tr('bridge-feat.s48'));
    if (result.value == null) {
      throw RequestException('BAD_REPLY', L10n.tr('bridge-feat.s49'));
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
      throw RequestException('BAD_REQUEST', L10n.tr('bridge-feat.s50'));
    }
    if (_viaFrames) {
      try {
        return _applyChange(
          name,
          enabled,
          await _gateway.pluginBundleSetEnabled(name, enabled),
        );
      } on RequestException catch (error) {
        // 新帧缺席（能力位有、帧没有）→ 旧帧 `plugin-settings` 同义。
        // 旧帧从 2.x 起就在，是这条路上唯一能用的开关通道。
        if (!_frameMissing(error)) rethrow;
        return _applyChange(
          name,
          enabled,
          await _gateway.pluginSettings(name, enabled),
        );
      }
    }
    final result = await _invoke(setBundleEnabledEndpoint, <String, dynamic>{
      'name': name,
      'enabled': enabled,
    });
    if (!result.ok) {
      throw _failure(
        result,
        enabled ? L10n.tr('bridge-feat.s51') : L10n.tr('bridge-feat.s52'),
      );
    }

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
      throw RequestException(
        'PLUGIN_APPLY_FAILED',
        L10n.tr('bridge-feat.s53', {'name': name, 'reason': reason}),
      );
    }
    if (application == 'cancelled') {
      throw RequestException(
        'PLUGIN_CANCELLED',
        L10n.tr('bridge-feat.s54', {'name': name}),
      );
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
      throw RequestException('BAD_REQUEST', L10n.tr('bridge-feat.s55'));
    }
    try {
      return await _gateway.pluginInspect(target);
    } on RequestException catch (error) {
      throw _frameFailure(error, L10n.tr('bridge-feat.s56'));
    }
  }

  /// 安装一个插件包。
  ///
  /// [installId] 由调用方生成（建议 UUID），后续 [installStatus] /
  /// [cancelInstall] 必须带同一个 id；不传则由内核自铸，此时可能查不到进度。
  Future<PluginInstallResult> install(String spec, {String? installId}) async {
    _ensureAvailable();
    final target = spec.trim();
    if (target.isEmpty) {
      throw RequestException('BAD_REQUEST', L10n.tr('bridge-feat.s55'));
    }
    try {
      return await _gateway.pluginInstall(target, installId: installId);
    } on RequestException catch (error) {
      throw _frameFailure(error, L10n.tr('bridge-feat.s57'));
    }
  }

  /// 查一次安装的进度。返回 null 表示内核没有这次安装的记录。
  ///
  /// 注意它只覆盖**安装子任务**，不代表整个更新/回滚结束。
  Future<ChangeResult?> installStatus(String installId) async {
    _ensureAvailable();
    final id = installId.trim();
    if (id.isEmpty) {
      throw RequestException('BAD_REQUEST', L10n.tr('bridge-feat.s58'));
    }
    try {
      return await _gateway.pluginInstallStatus(id);
    } on RequestException catch (error) {
      throw _frameFailure(error, L10n.tr('bridge-feat.s59'));
    }
  }

  /// 取消一次安装。回包可能是 `cancelled` / `too-late` / `not-running`。
  Future<PluginInstallCancellation> cancelInstall(String installId) async {
    _ensureAvailable();
    final id = installId.trim();
    if (id.isEmpty) {
      throw RequestException('BAD_REQUEST', L10n.tr('bridge-feat.s60'));
    }
    try {
      return await _gateway.pluginInstallCancel(id);
    } on RequestException catch (error) {
      throw _frameFailure(error, L10n.tr('bridge-feat.s61'));
    }
  }

  /// 卸载插件包。成功返回 [ChangeResult]，失败抛中文 [RequestException]。
  Future<ChangeResult> remove(String name) async {
    _ensureAvailable();
    final target = name.trim();
    if (target.isEmpty) {
      throw RequestException('BAD_REQUEST', L10n.tr('bridge-feat.s62'));
    }
    try {
      return _checkChange(
        target,
        L10n.tr('bridge-feat.s63'),
        await _gateway.pluginRemove(target),
      );
    } on RequestException catch (error) {
      throw _frameFailure(error, L10n.tr('bridge-feat.s64'));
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
      throw RequestException('BAD_REQUEST', L10n.tr('bridge-feat.s65'));
    }
    try {
      return await _gateway.pluginUpdate(name: target, version: next);
    } on RequestException catch (error) {
      throw _frameFailure(error, L10n.tr('bridge-feat.s66'));
    }
  }

  /// 列某个包已发布的版本。返回 `listed` 为假时看 `problem` / `reason`。
  Future<PluginVersionList> versions(String name) async {
    _ensureAvailable();
    final target = name.trim();
    if (target.isEmpty) {
      throw RequestException('BAD_REQUEST', L10n.tr('bridge-feat.s67'));
    }
    try {
      return await _gateway.pluginVersions(target);
    } on RequestException catch (error) {
      throw _frameFailure(error, L10n.tr('bridge-feat.s68'));
    }
  }

  /// 列已配置的插件源。
  Future<PluginRegistriesConfig> registries() async {
    _ensureAvailable();
    try {
      return await _gateway.pluginRegistries();
    } on RequestException catch (error) {
      throw _frameFailure(error, L10n.tr('bridge-feat.s69'));
    }
  }

  /// 启用/停用**单个插件组件**（bundle 里的一个 entry，不是整包）。
  Future<ChangeResult> setEntryEnabled(String id, bool enabled) async {
    _ensureAvailable();
    final target = id.trim();
    if (target.isEmpty) {
      throw RequestException('BAD_REQUEST', L10n.tr('bridge-feat.s70'));
    }
    try {
      return _checkChange(
        target,
        enabled ? L10n.tr('bridge-feat.s71') : L10n.tr('bridge-feat.s72'),
        await _gateway.pluginEntrySetEnabled(target, enabled),
      );
    } on RequestException catch (error) {
      throw _frameFailure(
        error,
        enabled ? L10n.tr('bridge-feat.s71') : L10n.tr('bridge-feat.s72'),
      );
    }
  }

  /// 写操作结果的统一判据：`failed` / `cancelled` 抛错，其余（含
  /// `restart-required`）算成功。
  ChangeResult _checkChange(String name, String action, ChangeResult change) {
    if (change.application == PluginApplication.failed ||
        change.error != null) {
      final detail = change.error?.displayText ?? '';
      final reason = detail.isEmpty ? '' : '：$detail';
      throw RequestException(
        'PLUGIN_APPLY_FAILED',
        L10n.tr('bridge-feat.s73', {
          'name': name,
          'action': action,
          'reason': reason,
        }),
      );
    }
    if (change.application == PluginApplication.cancelled) {
      throw RequestException(
        'PLUGIN_CANCELLED',
        L10n.tr('bridge-feat.s74', {'name': name, 'action': action}),
      );
    }
    return change;
  }

  /// 帧路径的错误翻译。帧的错误码与内核端点不是同一套，这里统一成中文。
  RequestException _frameFailure(RequestException error, String action) {
    final reason = switch (error.code) {
      'PLUGIN_RESULT_PENDING' => L10n.tr('bridge-feat.s75', {'action': action}),
      'PLUGIN_APPLY_FAILED' => L10n.tr('bridge-feat.s76', {'action': action}),
      'NOT_SUPPORTED' => L10n.tr('bridge-feat.s77', {'action': action}),
      'TIMEOUT' => L10n.tr('bridge-feat.s78', {'action': action}),
      'NOT_CONNECTED' => L10n.tr('bridge-feat.s79', {'action': action}),
      _ => '',
    };
    if (reason.isEmpty) return error;
    return RequestException(error.code, '$reason（${error.message}）');
  }

  void _ensureAvailable() {
    if (!available) {
      throw RequestException('NOT_SUPPORTED', L10n.tr('bridge-feat.s80'));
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
      throw RequestException(
        'PLUGIN_APPLY_FAILED',
        L10n.tr('bridge-feat.s53', {'name': name, 'reason': reason}),
      );
    }
    if (change.application == PluginApplication.cancelled) {
      throw RequestException(
        'PLUGIN_CANCELLED',
        L10n.tr('bridge-feat.s54', {'name': name}),
      );
    }
    return change.enabled ?? enabled;
  }

  /// 帧是否「协议里有这一帧、但这台桥没实现」。
  ///
  /// 与网络/权限错误区分开：只在这两种码下才走旧通道，否则会把真错误
  /// 伪装成「降级成功」。
  static bool _frameMissing(RequestException error) {
    final code = error.code.toUpperCase();
    return code == 'NOT_IMPLEMENTED' ||
        code == 'UNKNOWN_TYPE' ||
        code == 'UNKNOWN_FRAME';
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
      throw RequestException('PLUGIN_CALL_FAILED', L10n.tr('bridge-feat.s81'));
    }
  }

  RequestException _failure(KernelCallResult result, String action) {
    final code = result.code ?? 'KERNEL_FAILED';
    final detail = result.message?.trim() ?? '';
    final reason = switch (code) {
      'gateway/endpoint-unknown' ||
      'kernel/endpoint-unknown' ||
      'ENDPOINT_NOT_FOUND' => L10n.tr('bridge-feat.s82', {'action': action}),
      'gateway/capability-missing' ||
      'CAPABILITY_MISSING' => L10n.tr('bridge-feat.s83', {'action': action}),
      'gateway/arguments-invalid' ||
      'ARGS_INVALID' => L10n.tr('bridge-feat.s84', {'action': action}),
      'gateway/access-denied' ||
      'gateway/scope-denied' ||
      'PERMISSION_DENIED' => L10n.tr('bridge-feat.s85', {'action': action}),
      'gateway/timeout' ||
      'kernel/timeout' ||
      'TIMEOUT' => L10n.tr('bridge-feat.s78', {'action': action}),
      'NOT_CONNECTED' ||
      'gateway/not-connected' => L10n.tr('bridge-feat.s79', {'action': action}),
      _ => '',
    };
    if (reason.isNotEmpty) {
      return RequestException(
        code,
        detail.isEmpty ? reason : '$reason（$detail）',
      );
    }
    if (detail.isNotEmpty) {
      return RequestException(
        code,
        L10n.tr('bridge-feat.s86', {'detail': detail}),
      );
    }
    return RequestException(code, L10n.tr('bridge-feat.s87', {'code': code}));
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
      throw RequestException('RISK_NOT_ACCEPTED', L10n.tr('bridge-feat.s88'));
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
        L10n.tr('bridge-feat.s89', {'actual': actual}),
        actualRuntimeVersion: actual,
      );
    }
    try {
      _checkChange(
        packageVersion,
        enabled ? L10n.tr('bridge-feat.s90') : L10n.tr('bridge-feat.s91'),
        change,
      );
    } on RequestException catch (e) {
      // 内核拒绝时桥不一定抛异常，而是把内核错误包成 ChangeResult.error，
      // `_checkChange` 再译成 PLUGIN_APPLY_FAILED 的中文消息。所以两个分支都要认。
      final actual = runtimeVersionFromKernelError(e.message);
      if (actual == null) rethrow;
      throw RequestException(
        'RUNTIME_VERSION_MISMATCH',
        L10n.tr('bridge-feat.s89', {'actual': actual}),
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
