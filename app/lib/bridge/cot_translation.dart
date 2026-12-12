/// 思考与回复的按需翻译（内核端点 `cotTranslation/*`，走 `dshrb-v1` 通用调用面）。
///
/// 协议事实来源：`dsh-remote-bridge/docs/api/asyncapi.yaml` 的「Translation endpoints
/// on this plane」一节与 `dsh-remote-bridge` issue #33；内核实现是
/// `@deepseek-ai/dsh-experimental-client-ui-cot-translation`。
///
/// ## 为什么不新增帧、也不新增 REST
///
/// 内核本来就有 `cotTranslation/limits` 与 `cotTranslation/translate` 两个端点，桥的
/// 白名单把「翻译文本」的能力面**一次**开放（issue #33 把它加进 `KERNEL_ALLOWLIST`），
/// 客户端复用既有的 `kernelCall()` 即可。新帧 / 新 REST 只会多一份真相。
///
/// ## 服务端硬闸：provider 与目标语言由**主机**决定
///
/// 内核 `CotTranslationController` 会拒掉「不是自己配的 provider / 不是自己配的语言」：
/// 调用方显式传 `provider` 且与主机配置不同 → `Translation provider is not selected`；
/// `targetLanguage` 非 `auto` 且与主机配置不同 → `Translation language is not selected`。
/// 所以本模块**从不**自选 provider 与语言，一律照抄 `limits` 返回的主机偏好；「翻译成
/// 什么语言」在设置页里调，不在聊天页里挑。这也是官方 App 的行为。
///
/// ## 缓存
///
/// 翻译结果是**纯函数**（同文本 + 同 provider + 同语言 → 同结果），所以在进程内按
/// 「provider|targetLanguage|text」缓存。内核自己也缓存（按 Session 扫日志找
/// `plugin:translator/result`），这里缓存是为了**开关瞬间重绘**不闪、也不重复打网络。
/// 缓存无上限但只存已翻译的短段落 —— 单条上限 [maxTextChars]，总条数受界面里出现的
/// 段落数约束，不做 LRU。
library;

import '../bridge/gateway.dart';
import '../design/l10n.dart';
import 'dlog.dart';

/// 内核端点名（白名单里那两条，`kernel-endpoints` 目录用它做键）。
const String kCotTranslationLimitsEndpoint = 'cotTranslation/limits';
const String kCotTranslationTranslateEndpoint = 'cotTranslation/translate';

/// 官方内核的默认单条文本上限（`TranslationRequest.text` 超过它会被内核拒）。
///
/// `limits` 返回的 `maxTextChars` 才是权威值；这个常量只在还没拿到 `limits` 时兜底。
const int kCotTranslationDefaultMaxTextChars = 8000;

/// 主机偏好：从 `cotTranslation/limits` 读出来的「能翻成什么」。
class CotTranslationSnapshot {
  const CotTranslationSnapshot({
    required this.maxTextChars,
    required this.provider,
    required this.targetLanguage,
    this.availableProviders = const [],
  });

  /// 单条文本上限（code point）。
  final int maxTextChars;

  /// 主机当前选中的 provider（`google` / `bing` / `deepseek-account` / `deepseek-official`）。
  final String provider;

  /// 主机当前选中的目标语言；`auto` 表示「跟随界面语言」。
  final String targetLanguage;

  /// 内核支持的 provider 全集（给设置页提示用，聊天页不展示）。
  final List<String> availableProviders;

  factory CotTranslationSnapshot.fromJson(Map<String, dynamic> json) {
    final prefs = json['preferences'];
    final providers = json['availableProviders'];
    return CotTranslationSnapshot(
      maxTextChars:
          (json['maxTextChars'] as num?)?.toInt() ??
          kCotTranslationDefaultMaxTextChars,
      provider: prefs is Map ? (prefs['provider'] ?? '') as String : '',
      targetLanguage: prefs is Map
          ? (prefs['targetLanguage'] ?? 'auto') as String
          : 'auto',
      availableProviders: [
        if (providers is List)
          for (final p in providers)
            if (p is String) p,
      ],
    );
  }

  /// 缓存键的前半段：同 provider + 同语言的结果才能复用。
  String get cacheKeyPrefix => '$provider|$targetLanguage';

  @override
  String toString() =>
      'CotTranslationSnapshot($provider→$targetLanguage, max=$maxTextChars)';
}

/// 翻译请求的结果：成功带译文，失败带可显示的原因。
///
/// 失败原因分三类，界面文案不同：
/// - 能力缺席（老桥 / 内核没装翻译 bundle）→ 调用方**不该**显示入口；
/// - 文本超限（`TRANSLATION_TOO_LONG` / 内核 `maxTextChars`）→ 提示「这段太长」；
/// - 其它（网络/配置/付费路由缺会话）→ 显示内核给的那句原因。
class CotTranslationResult {
  const CotTranslationResult.ok(this.text) : ok = true, reason = null;

  const CotTranslationResult.failed(this.reason) : ok = false, text = null;

  final bool ok;
  final String? text;
  final String? reason;
}

/// 进程内译文缓存（同文本 + 同 provider + 同语言）。
class CotTranslationCache {
  final Map<String, String> _byKey = {};

  int get length => _byKey.length;

  String? lookup(String prefix, String text) => _byKey['$prefix|$text'];

  void store(String prefix, String text, String translated) {
    _byKey['$prefix|$text'] = translated;
  }

  void clear() => _byKey.clear();
}

/// 翻译能力：判断可用性 + 调端点 + 缓存。一个 `GatewayClient` 一个实例。
class CotTranslator {
  CotTranslator(this._gateway);

  final GatewayClient _gateway;
  final CotTranslationCache _cache = CotTranslationCache();

  CotTranslationSnapshot? _snapshot;
  bool _loadingSnapshot = false;

  /// 目录里的端点（老桥没有 `dshrb-v1` ⇒ 目录为空 ⇒ 这里为 null）。
  bool get _limitsEndpointAvailable =>
      _gateway.kernelEndpoint(kCotTranslationLimitsEndpoint) != null;

  bool get _translateEndpointAvailable =>
      _gateway.kernelEndpoint(kCotTranslationTranslateEndpoint) != null;

  /// 这台主机能不能做翻译。
  ///
  /// 判据三层，缺一不可：
  /// 1. 能力位 `translation-v1`（桥现算：两个端点都在内核目录里）；
  /// 2. 目录里真有这两个端点（白名单 ∩ 内核）；
  /// 3. `kernel-call-v1` 开着（否则 `kernelCall()` 本身就不可用）。
  ///
  /// 为什么不用 `kernelCallsEnabled` 代替：翻译 bundle 是内核**可选**插件，
  /// 没装它时 `kernel-call-v1` 仍为真 —— 只看那条会出入口、点下去必然
  /// `kernel/endpoint-unknown`。
  bool get supported =>
      _gateway.hasCapability('translation-v1') &&
      _gateway.kernelCallsEnabled &&
      _limitsEndpointAvailable &&
      _translateEndpointAvailable;

  /// 已读到的快照（没读到 / 读失败时为 null）。
  CotTranslationSnapshot? get snapshot => _snapshot;

  /// 读主机偏好（`cotTranslation/limits`）。**不传任何参数** —— 内核描述符是
  /// `invocation.kind: direct`，`wires` 为空，带键会被 strict codec 拒。
  ///
  /// 幂等：同一实例只读一次（主机偏好运行期不会变），失败可重试。
  Future<CotTranslationSnapshot?> loadSnapshot() async {
    final cached = _snapshot;
    if (cached != null) return cached;
    if (!supported || _loadingSnapshot) return null;
    _loadingSnapshot = true;
    try {
      final res = await _gateway.kernelCall(kCotTranslationLimitsEndpoint);
      final obj = res.object;
      if (!res.ok || obj == null) {
        DshLog.w('cotTranslation/limits 失败: ${res.code} ${res.message}');
        return null;
      }
      final snapshot = CotTranslationSnapshot.fromJson(obj);
      _snapshot = snapshot;
      return snapshot;
    } finally {
      _loadingSnapshot = false;
    }
  }

  /// 翻译一段文本。
  ///
  /// [sessionId] **必须**给：桥的白名单给 `translate` 声明了 `sessions` 第二维权限，
  /// 取不到 `request.sessionId` 时按「不可见」直接回 `chat/session-not-found` ——
  /// 没有「匿名翻译」这条路（见 bridge `kernel-allowlist.ts` 的条目注释）。
  /// 付费 provider（`deepseek-account` / `deepseek-official`）另外还要它才能算账，
  /// 缺了会回 `TRANSLATION_SESSION_REQUIRED`。
  ///
  /// 返回值**永远不抛**：翻译是「用户点一下」的附加动作，失败显示一句话即可，
  /// 不该让整页红一片。
  Future<CotTranslationResult> translate(
    String text, {
    String? sessionId,
    String? sourceLanguage,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return CotTranslationResult.failed(L10n.tr('bridge-core.s45'));
    }
    if (!supported) {
      return CotTranslationResult.failed(L10n.tr('bridge-core.s46'));
    }
    if (sessionId == null || sessionId.isEmpty) {
      // 桥的白名单要求 sessions 维度，没有会话 id 一定被拒 —— 早点说清楚，
      // 别让用户等一次往返才看到 chat/session-not-found。
      return CotTranslationResult.failed(L10n.tr('bridge-core.s47'));
    }
    final snap = await loadSnapshot();
    if (snap == null) {
      return CotTranslationResult.failed(L10n.tr('bridge-core.s48'));
    }
    if (trimmed.runes.length > snap.maxTextChars) {
      return CotTranslationResult.failed(
        L10n.tr('bridge-core.s49', {'max': snap.maxTextChars}),
      );
    }
    final prefix = snap.cacheKeyPrefix;
    final hit = _cache.lookup(prefix, trimmed);
    if (hit != null) return CotTranslationResult.ok(hit);

    // `request` 的键**严格**：内核 codec 多一个少一个都拒。可选项只在有值时带。
    final request = <String, dynamic>{
      'text': trimmed,
      // `targetLanguage` 必填；照抄主机偏好（`auto` 表示跟随界面语言）。
      'targetLanguage': snap.targetLanguage,
      if (sourceLanguage != null && sourceLanguage.isNotEmpty)
        'sourceLanguage': sourceLanguage,
      // **不传 provider**：让内核用主机配置。传了且与主机不同会被硬闸拒。
      'sessionId': sessionId,
    };
    final res = await _gateway.kernelCall(
      kCotTranslationTranslateEndpoint,
      args: {'request': request},
      // 翻译要走网络（bing/google），给足余量；比默认 35s 长。
      timeout: const Duration(seconds: 45),
    );
    if (!res.ok) {
      return CotTranslationResult.failed(_humanizeError(res.code, res.message));
    }
    final value = res.value;
    if (value is! String || value.trim().isEmpty) {
      return CotTranslationResult.failed(L10n.tr('bridge-core.s50'));
    }
    _cache.store(prefix, trimmed, value);
    return CotTranslationResult.ok(value);
  }

  /// 内核错误码 → 一句人话。未知码原样带上，别吞掉排障信息。
  static String _humanizeError(String? code, String? message) {
    switch (code) {
      case 'kernel/endpoint-unknown':
        return L10n.tr('bridge-core.s51');
      case 'METHOD_NOT_ALLOWED':
        return L10n.tr('bridge-core.s52');
      case 'chat/session-not-found':
        return L10n.tr('bridge-core.s53');
      case 'call/timeout':
        return L10n.tr('bridge-core.s54');
      case 'cotTranslation/failed':
        // 内核把所有失败都收成一个码，真正原因在 message 里。
        final m = message ?? '';
        if (m.contains('provider')) return L10n.tr('bridge-core.s56');
        if (m.contains('language')) return L10n.tr('bridge-core.s55');
        if (m.contains('SESSION_REQUIRED')) return L10n.tr('bridge-core.s57');
        if (m.contains('TOO_LONG')) return L10n.tr('bridge-core.s58');
        return L10n.tr('bridge-core.s59');
      default:
        return message?.isNotEmpty == true
            ? message!
            : L10n.tr('bridge-core.s60', {
                'code': code ?? L10n.tr('bridge-core.s73'),
              });
    }
  }

  /// 清缓存（切换主机 / 断开重连时调用）。
  void clearCache() {
    _cache.clear();
    _snapshot = null;
  }
}
