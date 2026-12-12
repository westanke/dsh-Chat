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
/// 所以本模块**从不**自选 provider 与语言；「翻译成什么语言」在设置页里调，不在聊天页里挑。
/// 唯一的例外是偏好为 `auto`（跟随界面语言）：内核不会替你展开它，`to=auto` 会被 provider
/// 拒绝（Bing 实测 HTTP 400），所以客户端按界面语言换成具体 tag 再发 —— 见
/// [resolveTargetLanguage]。
///
/// ## 缓存
///
/// 翻译结果是**纯函数**（同文本 + 同 provider + 同语言 → 同结果），所以在进程内按
/// 「provider|targetLanguage|text」缓存。内核自己也缓存（按 Session 扫日志找
/// `plugin:translator/result`），这里缓存是为了**开关瞬间重绘**不闪、也不重复打网络。
/// 缓存无上限但只存已翻译的短段落 —— 单条上限 [maxTextChars]，总条数受界面里出现的
/// 段落数约束，不做 LRU。
library;

import 'package:flutter/foundation.dart';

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
    // 缓存键用**解析后**的语言：界面语言一换（auto 档），旧译文不能复用。
    final resolvedTarget = resolveTargetLanguage(snap.targetLanguage);
    final prefix = '${snap.provider}|$resolvedTarget';
    final hit = _cache.lookup(prefix, trimmed);
    if (hit != null) return CotTranslationResult.ok(hit);

    // 超长就**分段翻再拼**（2026-12-12：用户报「翻译没一次成功过」——宿主的
    // 单次上限是 4000 个 UTF-16 单元，本会话的回复普遍超过它，旧实现直接拒）。
    // 段落优先、段落太长按句切、再不行硬切；宁可多跑几次也不给一句「太长」。
    final chunks = trimmed.runes.length > snap.maxTextChars
        ? splitForTranslation(trimmed, snap.maxTextChars)
        : <String>[trimmed];
    if (chunks.length > 1) {
      DshLog.w('translate 分段: ${chunks.length} 段 (max=${snap.maxTextChars})');
    }
    final parts = <String>[];
    for (final chunk in chunks) {
      final one = await _translateChunk(
        chunk,
        snap,
        sessionId: sessionId,
        sourceLanguage: sourceLanguage,
      );
      if (!one.ok) return one;
      parts.add(one.text!);
    }
    final joined = parts.join('\n\n');
    _cache.store(prefix, trimmed, joined);
    return CotTranslationResult.ok(joined);
  }

  /// 翻**一段**（已保证不超过 `maxTextChars`）。
  Future<CotTranslationResult> _translateChunk(
    String text,
    CotTranslationSnapshot snap, {
    required String sessionId,
    String? sourceLanguage,
  }) async {
    // `request` 的键**严格**：内核 codec 多一个少一个都拒。可选项只在有值时带。
    final request = <String, dynamic>{
      'text': text,
      // `targetLanguage` 必填。主机偏好是 `auto` 时必须换成具体语言 ——
      // 内核把偏好原样拼进 provider 请求，Bing 收到 `to=auto` 直接 400。
      'targetLanguage': resolveTargetLanguage(snap.targetLanguage),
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
      // 内核把所有失败都收成 cotTranslation/failed + 'Translation failed'，
      // 真原因到不了客户端（Host 侧 RemoteError 丢了 message）。码与原始 message
      // 至少落一份日志，下次真机复现能看。
      DshLog.w('translate 失败: code=${res.code} msg=${res.message}');
      return CotTranslationResult.failed(_humanizeError(res.code, res.message));
    }
    final value = res.value;
    if (value is! String || value.trim().isEmpty) {
      DshLog.w('translate 返回空 (code=${res.code})');
      return CotTranslationResult.failed(L10n.tr('bridge-core.s50'));
    }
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

/// 把主机偏好语言解析成真正发给 provider 的 tag。
///
/// 主机偏好可以是 `auto`（「跟随界面语言」）。**不能把 `auto` 原样发下去**：
/// 内核把 `targetLanguage` 直接拼进 provider 的请求，Bing 的
/// `?to=auto` 实测返回 HTTP 400（2026-12-12 真机复现，本机 curl 复验），
/// 表现为每次翻译都失败、且宿主把原因吞成 `Translation failed`。
/// 官方 Web 客户端的语义就是「auto 由客户端按浏览器区域语言展开」。
///
/// 返回 `zh-Hans` / `en`：内核的 `language()` 会把 `zh-*` 再映射成
/// provider 自己的写法（Google `zh-CN`、Bing `zh-Hans`），所以这里给 provider
/// 无关的 tag 就够。
@visibleForTesting
String resolveTargetLanguage(String preferred, {bool? englishUi}) {
  final p = preferred.trim();
  if (p.isNotEmpty && p.toLowerCase() != 'auto') return p;
  final en = englishUi ?? LocaleController.instance.isEnglish;
  return en ? 'en' : 'zh-Hans';
}

/// 把长文切成若干段，每段不超过 [maxChars]（rune 计）。
///
/// 分段策略（从贵到便宜，只在必要时下沉）：
/// 1. 空行分段（段落）—— 翻出来最自然，段间空行保留；
/// 2. 单段仍超限就按句末标点（。！？；.!?;）切；
/// 3. 还没有就按 rune 硬切（URL、长表格行、无标点长串）。
///
/// 预算取 `maxChars` 的 3/4：内核按 UTF-16 计数，中文/emoji 的 rune 与 code unit
/// 不等长，留四分之一余量免得「正好超一格」被拒。
@visibleForTesting
List<String> splitForTranslation(String text, int maxChars) {
  final limit = maxChars <= 0 ? 4000 : maxChars;
  final budget = limit <= 4 ? limit : (limit * 3 ~/ 4);
  final out = <String>[];
  var buf = StringBuffer();
  var bufLen = 0;

  void flush() {
    final s = buf.toString().trim();
    if (s.isNotEmpty) out.add(s);
    buf = StringBuffer();
    bufLen = 0;
  }

  for (final para in text.split(RegExp(r'\n{2,}'))) {
    final len = para.runes.length;
    if (len > budget) {
      flush();
      out.addAll(_splitBySentences(para, budget));
      continue;
    }
    // 段间空行算进下一个候选的长度账里（拼起来会多 2 个字符）。
    final extra = bufLen == 0 ? 0 : 2;
    if (bufLen + extra + len > budget) {
      flush();
      buf.write(para);
      bufLen = len;
    } else {
      if (bufLen > 0) buf.write('\n\n');
      buf.write(para);
      bufLen += extra + len;
    }
  }
  flush();
  if (out.isEmpty) {
    final only = text.trim();
    return only.isEmpty ? const <String>[] : <String>[only];
  }
  return out;
}

/// 单段超限：按句末标点切；单句仍超限就硬切。
List<String> _splitBySentences(String para, int budget) {
  final out = <String>[];
  var buf = StringBuffer();
  var bufLen = 0;

  void flush() {
    final s = buf.toString().trim();
    if (s.isNotEmpty) out.add(s);
    buf = StringBuffer();
    bufLen = 0;
  }

  for (final sentence in _sentences(para)) {
    final len = sentence.runes.length;
    if (len > budget) {
      flush();
      out.addAll(_hardCut(sentence, budget));
      continue;
    }
    if (bufLen + len > budget) flush();
    buf.write(sentence);
    bufLen += len;
  }
  flush();
  return out.where((s) => s.isNotEmpty).toList();
}

/// 按句末标点（含换行）切开，标点留在前一句末尾。
Iterable<String> _sentences(String text) sync* {
  var start = 0;
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (c == 0x3002 || // 。
        c == 0xFF01 || // ！
        c == 0xFF1F || // ？
        c == 0xFF1B || // ；
        c == 0x0A ||
        c == 0x21 ||
        c == 0x3F ||
        c == 0x3B) {
      yield text.substring(start, i + 1);
      start = i + 1;
    }
  }
  if (start < text.length) yield text.substring(start);
}

/// 按 rune 硬切（不拆代理对）。
List<String> _hardCut(String text, int budget) {
  final out = <String>[];
  final runes = text.runes.toList();
  for (var i = 0; i < runes.length; i += budget) {
    final end = (i + budget < runes.length) ? i + budget : runes.length;
    out.add(String.fromCharCodes(runes.sublist(i, end)));
  }
  return out;
}
