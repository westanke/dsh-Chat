/// 插件市场（只读）：索引列表、搜索、条目详情（issue #9）。
///
/// 端点白名单见 dsh-remote-bridge `src/host/bridge/kernel-allowlist.ts` 的
/// 「插件市场与产品分析（只读）」段，三个端点早已放行，本仓此前一行没用上。
///
/// 内核侧事实来源 `@deepseek-ai/dsh-plugin-market`（0.2.2-rc.5）：
/// - `listIndexes()` 无参，返回 `[{url, title?, description?, error?}]`；
/// - `search(url, query)`，`query` 是**必填的整个对象**（`sort` / `offset` / `limit` 必填），
///   返回 `{url, title, description?, metadata, fetchedAt, entries, total, nextOffset}`；
/// - `readEntryDetail(url, name, version, language, options)`，返回详情文档。
///
/// 标题/描述/分类都是**本地化对象**（`{zh-CN: '…', en: '…'}`，也可能直接是字符串），
/// 取值统一走 [_localized]：先中文，再第一条，都没有就空。
///
/// 这里只做「调用 + 容错解析 + 中文错误」，不缓存、不持有 UI 状态。
library;

import '../design/l10n.dart';
import 'gateway.dart';

/// 一个市场索引源。
class MarketIndexSource {
  const MarketIndexSource({
    required this.url,
    this.title,
    this.description,
    this.error,
  });

  final String url;
  final String? title;
  final String? description;

  /// 上次读取失败的原文；null 表示可用。
  final String? error;

  bool get usable => error == null;

  /// 展示名：标题 → 主机名 → URL。
  String get label => title?.isNotEmpty == true ? title! : _hostOf(url);

  static MarketIndexSource? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final url = _str(raw['url']);
    if (url.isEmpty) return null;
    return MarketIndexSource(
      url: url,
      title: _localized(raw['title']),
      description: _localized(raw['description']),
      error: _strOrNull(raw['error']),
    );
  }
}

/// 安装状态（内核 `installationOf` 的五个取值）。
enum MarketInstallState {
  installed('installed', 'bridge-feat.s92'),
  updateAvailable('update-available', 'bridge-feat.s93'),
  notInstalled('not-installed', 'bridge-feat.s94'),
  provided('provided', 'bridge-feat.s95'),
  differentVersion('different-version', 'bridge-feat.s96'),
  unknown('', 'bridge-feat.s25');

  const MarketInstallState(this.wire, this._labelKey);
  final String wire;
  final String _labelKey;

  /// 本地化名称（列表行直接用）。
  String get label => L10n.tr(_labelKey);

  static MarketInstallState fromWire(Object? raw) {
    if (raw is! String) return unknown;
    for (final value in values) {
      if (value != unknown && value.wire == raw) return value;
    }
    return unknown;
  }
}

/// 市场里的一条插件。
class MarketEntry {
  const MarketEntry({
    required this.name,
    required this.title,
    this.description,
    this.author,
    this.icon,
    this.defaultVersion,
    this.installState = MarketInstallState.unknown,
    this.installedVersion,
  });

  final String name;

  /// 展示名；市场没给标题时用包名。
  final String title;
  final String? description;
  final String? author;
  final String? icon;
  final String? defaultVersion;
  final MarketInstallState installState;
  final String? installedVersion;

  static MarketEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = _str(raw['name']);
    if (name.isEmpty) return null;
    final installation = raw['installation'];
    final installMap = installation is Map ? installation : const {};
    return MarketEntry(
      name: name,
      title: _localized(raw['title']) ?? name,
      description: _localized(raw['description']),
      author: _strOrNull(raw['author']),
      icon: _strOrNull(raw['icon']),
      defaultVersion: _strOrNull(raw['defaultVersion']),
      installState: MarketInstallState.fromWire(installMap['status']),
      installedVersion: _strOrNull(installMap['installedVersion']),
    );
  }
}

/// 一页搜索结果。
class MarketPage {
  const MarketPage({
    required this.entries,
    required this.total,
    required this.nextOffset,
    this.indexTitle,
  });

  final List<MarketEntry> entries;
  final int total;

  /// 下一页的 offset；null 表示没有下一页。
  final int? nextOffset;
  final String? indexTitle;

  bool get hasMore => nextOffset != null;

  static MarketPage fromJson(Map<String, dynamic> raw) {
    final list = raw['entries'];
    final entries = <MarketEntry>[];
    if (list is List) {
      for (final item in list) {
        final entry = MarketEntry.fromJson(item);
        if (entry != null) entries.add(entry);
      }
    }
    final total = raw['total'];
    final next = raw['nextOffset'];
    return MarketPage(
      entries: entries,
      total: total is num ? total.toInt() : entries.length,
      nextOffset: next is num ? next.toInt() : null,
      indexTitle: _localized(raw['title']),
    );
  }
}

/// 插件市场门面：能力探测 + 三个只读端点 + 中文错误。
class PluginMarketCenter {
  PluginMarketCenter(
    GatewayClient gateway, {
    PluginMarketKernelCall? kernelCall,
    this.availableOverride,
  }) : _gateway = gateway,
       _kernelCall =
           kernelCall ??
           ((String endpoint, Map<String, dynamic>? args) =>
               gateway.kernelCall(endpoint, args: args));

  static const listIndexesEndpoint = 'pluginMarket/listIndexes';
  static const searchEndpoint = 'pluginMarket/search';
  static const readEntryDetailEndpoint = 'pluginMarket/readEntryDetail';

  /// 一页最多 100 条（内核 `MAX_LIMIT`）；默认取 20，手机上够滚两屏。
  static const int maxLimit = 100;
  static const int defaultLimit = 20;

  final GatewayClient _gateway;
  final PluginMarketKernelCall _kernelCall;

  /// 测试/上层强制指定能力状态；null 表示按连接能力位与端点目录实时判断。
  final bool? availableOverride;

  /// 是否具备市场能力：`kernel-call-v1` + 端点目录里有 `pluginMarket/search`。
  ///
  /// 与 [PluginCenter.available] 同一口径：不读 `plugin-management-v1`，
  /// 因为那是插件**管理**帧族的能力位，市场是内核端点，两者互相独立。
  bool get available {
    final forced = availableOverride;
    if (forced != null) return forced;
    return _gateway.kernelCallsEnabled &&
        _gateway.kernelEndpoint(searchEndpoint) != null;
  }

  /// 配置的索引源（不触发抓取）。
  Future<List<MarketIndexSource>> listIndexes() async {
    final result = await _invoke(listIndexesEndpoint, null);
    final list = result.value;
    final out = <MarketIndexSource>[];
    if (list is List) {
      for (final item in list) {
        final source = MarketIndexSource.fromJson(item);
        if (source != null) out.add(source);
      }
    }
    return out;
  }

  /// 搜一页。`text` 为空时内核返回该索引的全部条目（按 `sort` 排序）。
  ///
  /// `sort` 必填：有搜索词按相关度，没有就按索引原序 —— 用户没主动排序时，
  /// 相关度对空词等同于原序（内核 `order` 的 `relevance` 分支就是这么做的）。
  Future<MarketPage> search(
    String url, {
    String text = '',
    int offset = 0,
    int limit = defaultLimit,
  }) async {
    final query = <String, dynamic>{
      'sort': {'kind': text.trim().isEmpty ? 'index' : 'relevance'},
      'offset': offset < 0 ? 0 : offset,
      'limit': limit.clamp(1, maxLimit),
      if (text.trim().isNotEmpty) 'text': text.trim(),
    };
    final result = await _invoke(searchEndpoint, {'url': url, 'query': query});
    final object = result.object;
    if (object == null) {
      throw RequestException('MARKET_BAD_RESPONSE', L10n.tr('bridge-feat.s97'));
    }
    return MarketPage.fromJson(object);
  }

  /// 读一条的详情（Markdown）。`language` 用 `zh-CN`，内核会按前缀回退到英文。
  ///
  /// 返回详情正文；内核没给文档时返回 null（条目没有 README 是常态，不是错误）。
  Future<String?> readDetail(
    String url,
    String name,
    String version, {
    String language = 'zh-CN',
  }) async {
    final result = await _invoke(readEntryDetailEndpoint, {
      'url': url,
      'name': name,
      'version': version,
      'language': language,
    });
    final object = result.object;
    if (object == null) return null;
    // 详情文档的形状随内核版本演进，取「第一个像正文的字段」，
    // 不认识的形状就明确返回 null，别把 JSON 原样糊到界面上。
    for (final key in const ['body', 'content', 'markdown', 'text']) {
      final value = object[key];
      if (value is String && value.trim().isNotEmpty) return value;
    }
    return null;
  }

  Future<KernelCallResult> _invoke(
    String endpoint,
    Map<String, dynamic>? args,
  ) async {
    try {
      final result = await _kernelCall(endpoint, args);
      if (result.ok) return result;
      throw _failure(result);
    } on RequestException {
      rethrow;
    } catch (_) {
      throw RequestException('MARKET_CALL_FAILED', L10n.tr('bridge-feat.s98'));
    }
  }

  RequestException _failure(KernelCallResult result) {
    final code = result.code ?? 'KERNEL_FAILED';
    final detail = result.message?.trim() ?? '';
    final reason = switch (code) {
      'gateway/endpoint-unknown' ||
      'kernel/endpoint-unknown' ||
      'ENDPOINT_NOT_FOUND' => L10n.tr('bridge-feat.s99'),
      'gateway/capability-missing' ||
      'CAPABILITY_MISSING' => L10n.tr('bridge-feat.s100'),
      'gateway/arguments-invalid' ||
      'ARGS_INVALID' => L10n.tr('bridge-feat.s101'),
      'gateway/access-denied' ||
      'gateway/scope-denied' ||
      'PERMISSION_DENIED' => L10n.tr('bridge-feat.s102'),
      'gateway/timeout' ||
      'kernel/timeout' ||
      'TIMEOUT' => L10n.tr('bridge-feat.s103'),
      'NOT_CONNECTED' || 'gateway/not-connected' => L10n.tr('bridge-feat.s104'),
      // 内核侧的市场错误码（dsh-plugin-market）。
      'plugin-market/unknown-index' => L10n.tr('bridge-feat.s105'),
      'plugin-market/invalid-index-url' => L10n.tr('bridge-feat.s106'),
      'plugin-market/fetch-failed' => L10n.tr('bridge-feat.s107'),
      'plugin-market/invalid-index' => L10n.tr('bridge-feat.s108'),
      'plugin-market/invalid-query' => L10n.tr('bridge-feat.s109'),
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
        L10n.tr('bridge-feat.s110', {'detail': detail}),
      );
    }
    return RequestException(code, L10n.tr('bridge-feat.s111', {'code': code}));
  }
}

// ── 容错解析小工具 ──

/// 本地化对象 → 展示文本：先中文，再第一条，都没有就 null。
String? _localized(Object? raw) {
  if (raw is String) return _strOrNull(raw);
  if (raw is Map) {
    for (final key in const ['zh-CN', 'zh', 'zh-Hans', 'zh_CN']) {
      final value = _strOrNull(raw[key]);
      if (value != null) return value;
    }
    for (final value in raw.values) {
      final text = _strOrNull(value);
      if (text != null) return text;
    }
  }
  return null;
}

String _str(Object? value) => value is String ? value.trim() : '';

String? _strOrNull(Object? value) {
  final text = _str(value);
  return text.isEmpty ? null : text;
}

String _hostOf(String url) {
  final uri = Uri.tryParse(url);
  return uri?.host.isNotEmpty == true ? uri!.host : url;
}

/// 内核调用的最小接口（测试注入用）。
typedef PluginMarketKernelCall = Future<KernelCallResult> Function(
  String endpoint,
  Map<String, dynamic>? args,
);
