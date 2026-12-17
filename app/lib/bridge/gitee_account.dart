/// Gitee 账号登录与「同账号自动发现地址」。
///
/// 桥端登录同一 Gitee 账号后，会把可达地址写到私有仓库 `dsh-rendezvous` 的
/// `state.json`（仓库私有，靠 Gitee 权限保密，不再需要房间密钥/二维码）。
/// 手机这里用 OAuth 授权码登录：本地起一个回环 HTTP 服务接回调，
/// 浏览器授权完把 code 换 token，再按账号读 `state.json`。
///
/// 回环端口固定 3090（与桥端一致）：Gitee 应用里登记的回调地址必须包含
/// `http://127.0.0.1:3090/manage/rendezvous/oauth/callback`。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../design/l10n.dart';
import 'hosts.dart';
import 'platform.dart';
import 'rendezvous.dart';

/// 与桥端共用同一个 Gitee OAuth 应用（个人自用；client_secret 随包分发）。
const String giteeClientId =
    'a00856a41c47e8b909c90e6767071a3fddaa11f2409ba882af74f5c447aefb78';
const String giteeClientSecret =
    'be4c64900662fe854fc20c4e7ed37ef1b5a6cf5cf735de98df46edd8d4c0052c';
const String giteeRedirectUri =
    'http://127.0.0.1:3090/manage/rendezvous/oauth/callback';
const String giteeRendezvousRepo = 'dsh-rendezvous';

const String _tokensKey = 'dsh.gitee.tokens';

class GiteeAccountException implements Exception {
  GiteeAccountException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 持久化的 Gitee 令牌（access 一天有效，refresh 用来续期）。
class GiteeTokens {
  GiteeTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    required this.login,
    this.platform = RendezvousPlatform.gitee,
  });

  final String accessToken;
  final String refreshToken;
  final int expiresAt;
  final String login;

  /// 令牌属于哪家平台（OAuth 登录只能是 gitee；令牌登录可选三家）。
  final RendezvousPlatform platform;

  Map<String, Object> toJson() => {
    'access': accessToken,
    'refresh': refreshToken,
    'expiresAt': expiresAt,
    'login': login,
    'platform': platform.name,
  };

  static GiteeTokens? tryParse(String raw) {
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return null;
      final access = m['access'] as String? ?? '';
      final refresh = m['refresh'] as String? ?? '';
      final login = m['login'] as String? ?? '';
      if (access.isEmpty && refresh.isEmpty) return null;
      return GiteeTokens(
        accessToken: access,
        refreshToken: refresh,
        expiresAt: (m['expiresAt'] as num?)?.toInt() ?? 0,
        login: login,
        // 老版本只存过 Gitee：没有这个键就继续按 Gitee 走。
        platform: RendezvousPlatform.fromWire(m['platform'] as String?),
      );
    } on FormatException {
      return null;
    }
  }
}

class GiteeAccountStore {
  GiteeAccountStore._();

  static Future<GiteeTokens?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_tokensKey);
    return raw == null ? null : GiteeTokens.tryParse(raw);
  }

  static Future<void> save(GiteeTokens tokens) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokensKey, jsonEncode(tokens.toJson()));
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokensKey);
  }
}

/// 登录结果：令牌 + 从私有仓库读到的 `state.json` 地址。
class GiteeDiscovery {
  GiteeDiscovery({
    required this.tokens,
    required this.addresses,
    required this.deviceName,
    required this.updatedAt,
    required this.autoPairKey,
    this.irohTicket,
    this.deviceId = '',
    this.bridgeVersion = '',
    this.manifestPath,
  });

  final GiteeTokens tokens;
  final List<String> addresses;
  final String deviceName;
  final String updatedAt;
  final String autoPairKey;

  /// 桥的 deviceId（会合文件里的稳定 id）：多服务端时用它区分「同一台桥的新旧记录」。
  final String deviceId;

  /// 桥版本（只用于列表展示，老桥没有就是空串）。
  final String bridgeVersion;

  /// 这台桥的清单文件路径（`hosts/<hash>.json`）；老桥回落 `state.json` 时是它。
  final String? manifestPath;

  /// 桥当前 iroh 端点的 ticket（`endpoint…`）。会合文件里带了就用，
  /// 不带说明 bridge 没开隧道（或刚开还没拿到）——此时照旧只走地址。
  final String? irohTicket;
}

/// 打开浏览器走 Gitee 授权，回环服务接收 code，返回令牌。
Future<GiteeTokens> giteeLogin() async {
  final server = await _bindCallbackServer();
  final state = _randomState();
  final authorizeUrl = Uri.https('gitee.com', '/oauth/authorize', {
    'client_id': giteeClientId,
    'redirect_uri': giteeRedirectUri,
    'response_type': 'code',
    'scope': 'projects user_info',
    'state': state,
  });

  final opened = await DshPlatform.openUrl(authorizeUrl.toString());
  if (!opened) {
    await server.close(force: true);
    throw GiteeAccountException(L10n.tr('bridge-feat.s135'));
  }

  String? code;
  String? error;
  try {
    final request = await server.first.timeout(const Duration(minutes: 5));
    final params = request.requestedUri.queryParameters;
    code = params['code'];
    error = params['error_description'] ?? params['error'];
    if (params['state'] != state) {
      error = L10n.tr('bridge-feat.s136');
      code = null;
    }
    request.response.headers.contentType = ContentType.html;
    final html = L10n.tr('bridge-feat.s137');
    request.response.write(
      '<!doctype html><meta charset="utf-8"><title>DSH Chat</title>'
      '<body style="font-family:system-ui;padding:40px">$html',
    );
    await request.response.close();
  } on TimeoutException {
    throw GiteeAccountException(L10n.tr('bridge-feat.s138'));
  } finally {
    await server.close(force: true);
  }

  if (code == null || code.isEmpty) {
    throw GiteeAccountException(
      error?.isNotEmpty == true
          ? L10n.tr('bridge-feat.s139', {'error': error})
          : L10n.tr('bridge-feat.s140'),
    );
  }
  return _exchangeCode(code);
}

/// 令牌模式：用户直接粘令牌（不跳 OAuth），读同一个私有会合仓库。
///
/// 与「用 Gitee 账号自动获取地址」二选一；粘贴的令牌多为长期令牌，所以不存
/// refresh_token、把过期时间放远，避免 `_ensureFresh` 误触发续期失败。
Future<GiteeDiscovery> loginWithGiteeToken(
  String token, {
  RendezvousPlatform platform = RendezvousPlatform.gitee,
}) async {
  final access = token.trim();
  if (access.isEmpty) {
    throw GiteeAccountException(
      L10n.tr('bridge-feat.s207', {'platform': platform.label}),
    );
  }
  final login = await _fetchLogin(access, platform);
  final tokens = GiteeTokens(
    accessToken: access,
    refreshToken: '',
    expiresAt: DateTime.now()
        .add(const Duration(days: 3650))
        .millisecondsSinceEpoch,
    login: login,
    platform: platform,
  );
  final hosts = await _fetchHostList(tokens);
  await GiteeAccountStore.save(tokens);
  return hosts.first;
}

/// 令牌模式：一次拿回该账号下全部桥（多服务端），按更新时间从新到旧。
Future<List<GiteeDiscovery>> loginWithGiteeTokenHosts(
  String token, {
  RendezvousPlatform platform = RendezvousPlatform.gitee,
}) async {
  final access = token.trim();
  if (access.isEmpty) {
    throw GiteeAccountException(
      L10n.tr('bridge-feat.s207', {'platform': platform.label}),
    );
  }
  final login = await _fetchLogin(access, platform);
  final tokens = GiteeTokens(
    accessToken: access,
    refreshToken: '',
    expiresAt: DateTime.now()
        .add(const Duration(days: 3650))
        .millisecondsSinceEpoch,
    login: login,
    platform: platform,
  );
  final hosts = await _fetchHostList(tokens);
  await GiteeAccountStore.save(tokens);
  return hosts;
}

/// 已登录则拉回该账号下全部桥（多服务端）：先列 `hosts/`，老桥回落 `state.json`。
Future<List<GiteeDiscovery>> discoverRendezvousHosts() async {
  var tokens = await GiteeAccountStore.load();
  if (tokens == null) throw GiteeAccountException(L10n.tr('bridge-feat.s142'));
  tokens = await _ensureFresh(tokens);
  final hosts = await _fetchHostList(tokens);
  await GiteeAccountStore.save(tokens);
  return hosts;
}

/// 用私有仓库下发的 autoPairKey 直接换设备令牌（不需要一次性配对码）。
Future<String> autoPairWithBridge(
  String baseUrl,
  String key,
  String deviceName,
) async {
  final base = baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.postUrl(
      Uri.parse('$base/api/v1/devices/auto-pair'),
    );
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode({'key': key, 'deviceName': deviceName}));
    final response = await request.close().timeout(const Duration(seconds: 12));
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode == 201) {
      final json = jsonDecode(body) as Map<String, dynamic>;
      final token = json['token'] as String? ?? '';
      if (token.isEmpty) {
        throw GiteeAccountException(L10n.tr('bridge-feat.s143'));
      }
      return token;
    }
    if (response.statusCode == 401) {
      throw GiteeAccountException(L10n.tr('bridge-feat.s144'));
    }
    throw GiteeAccountException(
      L10n.tr('bridge-feat.s145', {'status': response.statusCode}),
    );
  } on GiteeAccountException {
    rethrow;
  } on Exception {
    throw GiteeAccountException(L10n.tr('bridge-feat.s146', {'base': base}));
  } finally {
    client.close(force: true);
  }
}

Future<HttpServer> _bindCallbackServer() async {
  try {
    return await HttpServer.bind(InternetAddress.loopbackIPv4, 3090);
  } on SocketException {
    throw GiteeAccountException(L10n.tr('bridge-feat.s147'));
  }
}

String _randomState() {
  final rnd = Random.secure();
  final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
  return base64Url.encode(bytes).replaceAll('=', '');
}

Future<GiteeTokens> _exchangeCode(String code) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.postUrl(
      Uri.parse('https://gitee.com/oauth/token'),
    );
    request.headers.contentType = ContentType(
      'application',
      'x-www-form-urlencoded',
      charset: 'utf-8',
    );
    request.write(
      Uri(
        queryParameters: {
          'grant_type': 'authorization_code',
          'code': code,
          'client_id': giteeClientId,
          'client_secret': giteeClientSecret,
          'redirect_uri': giteeRedirectUri,
        },
      ).query,
    );
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode != 200) {
      throw GiteeAccountException(_oauthError(body));
    }
    final json = jsonDecode(body) as Map<String, dynamic>;
    final access = json['access_token'] as String? ?? '';
    final refresh = json['refresh_token'] as String? ?? '';
    final expiresIn = (json['expires_in'] as num?)?.toInt() ?? 86400;
    if (access.isEmpty) {
      throw GiteeAccountException(L10n.tr('bridge-feat.s148'));
    }
    final login = await _fetchLogin(access, RendezvousPlatform.gitee);
    final tokens = GiteeTokens(
      accessToken: access,
      refreshToken: refresh,
      expiresAt: DateTime.now().millisecondsSinceEpoch + expiresIn * 1000,
      login: login,
    );
    await GiteeAccountStore.save(tokens);
    return tokens;
  } on GiteeAccountException {
    rethrow;
  } on Exception {
    throw GiteeAccountException(L10n.tr('bridge-feat.s149'));
  } finally {
    client.close(force: true);
  }
}

String _oauthError(String body) {
  try {
    final json = jsonDecode(body);
    if (json is Map) {
      final desc = json['error_description'] ?? json['error'];
      if (desc is String && desc.isNotEmpty) {
        return L10n.tr('bridge-feat.s150', {'desc': desc});
      }
    }
  } on FormatException {
    // 非 JSON：按通用文案处理。
  }
  return L10n.tr('bridge-feat.s151');
}

Future<GiteeTokens> _ensureFresh(GiteeTokens tokens) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  if (tokens.expiresAt > 0 && tokens.expiresAt - now > 120000) return tokens;
  if (tokens.refreshToken.isEmpty) {
    throw GiteeAccountException(L10n.tr('bridge-feat.s152'));
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.postUrl(
      Uri.parse('https://gitee.com/oauth/token'),
    );
    request.headers.contentType = ContentType(
      'application',
      'x-www-form-urlencoded',
      charset: 'utf-8',
    );
    request.write(
      Uri(
        queryParameters: {
          'grant_type': 'refresh_token',
          'refresh_token': tokens.refreshToken,
          'client_id': giteeClientId,
          'client_secret': giteeClientSecret,
        },
      ).query,
    );
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode != 200) {
      throw GiteeAccountException(L10n.tr('bridge-feat.s152'));
    }
    final json = jsonDecode(body) as Map<String, dynamic>;
    final access = json['access_token'] as String? ?? '';
    if (access.isEmpty) {
      throw GiteeAccountException(L10n.tr('bridge-feat.s152'));
    }
    return GiteeTokens(
      accessToken: access,
      refreshToken: json['refresh_token'] as String? ?? tokens.refreshToken,
      expiresAt:
          DateTime.now().millisecondsSinceEpoch +
          ((json['expires_in'] as num?)?.toInt() ?? 86400) * 1000,
      login: tokens.login,
      platform: tokens.platform,
    );
  } finally {
    client.close(force: true);
  }
}

Future<String> _fetchLogin(
  String access,
  RendezvousPlatform platform,
) async {
  final json = await _apiGet(platform, '/user', access);
  final login = json['login'] as String? ?? '';
  if (login.isEmpty) throw GiteeAccountException(L10n.tr('bridge-feat.s153'));
  return login;
}

class _RendezvousState {
  _RendezvousState(
    this.addresses,
    this.deviceName,
    this.updatedAt,
    this.autoPairKey, {
    this.irohTicket,
    this.deviceId = '',
    this.bridgeVersion = '',
    this.manifestPath,
  });

  final List<String> addresses;
  final String deviceName;
  final String updatedAt;
  final String autoPairKey;

  /// `state.json` 的 `iroh.ticket`；没有该字段就是 null（桥没开隧道）。
  final String? irohTicket;
  final String deviceId;
  final String bridgeVersion;
  final String? manifestPath;

  GiteeDiscovery toDiscovery(GiteeTokens tokens) => GiteeDiscovery(
    tokens: tokens,
    addresses: addresses,
    deviceName: deviceName,
    updatedAt: updatedAt,
    autoPairKey: autoPairKey,
    irohTicket: irohTicket,
    deviceId: deviceId,
    bridgeVersion: bridgeVersion,
    manifestPath: manifestPath,
  );
}

/// 该账号下**全部**桥：先列 `hosts/`（多服务端，每台一份），再补 `state.json`。
///
/// `state.json` 只有一份、会被后发布的桥覆盖，所以它只当「还没升级的老桥」兜底；
/// 按 `deviceId` 去重时它不会顶掉 `hosts/` 里的同一条。
Future<List<GiteeDiscovery>> _fetchHostList(GiteeTokens tokens) async {
  final platform = tokens.platform;
  final base = '/repos/${tokens.login}/$giteeRendezvousRepo/contents';
  Map<String, dynamic>? legacy;
  GiteeAccountException? legacyError;
  try {
    legacy = await _apiGet(platform, '$base/state.json', tokens.accessToken);
  } on GiteeAccountException catch (e) {
    legacyError = e;
  }

  final out = <GiteeDiscovery>[];
  final seen = <String>{};
  dynamic dir;
  try {
    dir = await _apiGetRaw(platform, '$base/hosts', tokens.accessToken);
  } on GiteeAccountException {
    dir = null; // 老账号还没有 hosts/：正常回落 state.json
  }
  if (dir is List) {
    for (final entry in dir.whereType<Map>()) {
      final path = entry['path'] as String?;
      final type = entry['type'] as String?;
      if (path == null || !path.endsWith('.json')) continue;
      if (type != null && type != 'file') continue;
      try {
        final file = await _apiGet(platform, '$base/$path', tokens.accessToken);
        final state = _stateFromContent(
          file,
          manifestPath: path,
          platform: platform,
        );
        if (state.deviceId.isNotEmpty && !seen.add(state.deviceId)) continue;
        out.add(state.toDiscovery(tokens));
      } on GiteeAccountException {
        continue; // 单份坏文件不拖垮整张表
      }
    }
  }
  if (legacy != null) {
    try {
      final state = _stateFromContent(
        legacy,
        manifestPath: 'state.json',
        platform: platform,
      );
      if (state.deviceId.isEmpty || seen.add(state.deviceId)) {
        out.add(state.toDiscovery(tokens));
      }
    } on GiteeAccountException {
      // 坏 state.json 不影响 hosts/ 的结果
    }
  }
  if (out.isEmpty) {
    if (legacyError != null && legacyError.message.contains('404')) {
      throw GiteeAccountException(
        _apiError(platform, 'bridge-feat.s154', 'bridge-feat.s212', {
          'login': tokens.login,
          'repo': giteeRendezvousRepo,
        }),
      );
    }
    throw GiteeAccountException(L10n.tr('bridge-feat.s155'));
  }
  out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  return out;
}

/// contents API 的单份文件 → 明文 state（`content` 是 base64，可能带换行）。
_RendezvousState _stateFromContent(
  Map<String, dynamic> json, {
  required String manifestPath,
  RendezvousPlatform platform = RendezvousPlatform.gitee,
}) {
  final content = json['content'] as String? ?? '';
  // 三家 contents API 的 base64 都可能夹换行/空格，按空白统一剥离。
  final clean = content.replaceAll(RegExp(r'\s'), '');
  final decoded = utf8.decode(
    base64.decode(clean.padRight((clean.length + 3) & ~3, '=')),
  );
  final state = jsonDecode(decoded);
  if (state is! Map) throw GiteeAccountException(L10n.tr('bridge-feat.s156'));
  final raw = state['addresses'];
  final addresses = raw is List
      ? raw.whereType<String>().where((a) => a.startsWith('http')).toList()
      : <String>[];
  if (addresses.isEmpty) {
    throw GiteeAccountException(L10n.tr('bridge-feat.s157'));
  }
  final autoPairKey = state['autoPairKey'] as String? ?? '';
  if (autoPairKey.isEmpty) {
    throw GiteeAccountException(
      _apiError(platform, 'bridge-feat.s158', 'bridge-feat.s213'),
    );
  }
  final rawIroh = state['iroh'];
  final irohTicket = rawIroh is Map
      ? DshHost.cleanTicket(rawIroh['ticket'])
      : null;
  return _RendezvousState(
    addresses,
    state['deviceName'] as String? ?? '',
    state['updatedAt'] as String? ?? '',
    autoPairKey,
    irohTicket: irohTicket,
    deviceId: state['deviceId'] as String? ?? '',
    bridgeVersion: state['bridge'] as String? ?? '',
    manifestPath: manifestPath,
  );
}

/// Gitee 沿用旧文案（s159 带 projects 提示），其余平台用带 {platform} 的通版。
String _apiError(
  RendezvousPlatform platform,
  String giteeKey,
  String genericKey, [
  Map<String, Object?> params = const {},
]) =>
    L10n.tr(
      platform == RendezvousPlatform.gitee ? giteeKey : genericKey,
      {'platform': platform.label, ...params},
    );

/// 鉴权/路径失败统一转成带平台名的文案；令牌本身永不进消息。
String _apiStatusError(RendezvousPlatform platform, int status) {
  if (status == 401) {
    return _apiError(platform, 'bridge-feat.s159', 'bridge-feat.s208');
  }
  if (status == 404) {
    return _apiError(platform, 'bridge-feat.s160', 'bridge-feat.s209');
  }
  return _apiError(
    platform,
    'bridge-feat.s161',
    'bridge-feat.s210',
    {'status': status},
  );
}

void _applyApiHeaders(
  HttpClientRequest request,
  RendezvousPlatform platform,
  String access,
) {
  request.headers
    ..set('Authorization', platform.authorization(access))
    ..set('Accept', platform.accept);
}

dynamic _apiGetRaw(
  RendezvousPlatform platform,
  String path,
  String access,
) async {
  // connectionTimeout 只管 TCP/TLS 建连；建连成功后若响应迟迟不回（弱网、CDN
  // 卡顿、被代理挂起），request.close() 会无限等待 —— 界面就永久卡在
  // 「正在读会合仓库…」既不成功也不报错。这里对整个请求加一道 deadline。
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.getUrl(
      Uri.parse('${platform.apiBase}$path'),
    );
    _applyApiHeaders(request, platform, access);
    final response = await request.close().timeout(
      const Duration(seconds: 20),
      onTimeout: () => throw const SocketException('gitee API response timeout'),
    );
    final body = await response.transform(utf8.decoder).join().timeout(
      const Duration(seconds: 20),
      onTimeout: () => throw const SocketException('gitee API body timeout'),
    );
    if (response.statusCode != 200) {
      throw GiteeAccountException(
        _apiStatusError(platform, response.statusCode),
      );
    }
    return jsonDecode(body);
  } finally {
    client.close(force: true);
  }
}

Future<Map<String, dynamic>> _apiGet(
  RendezvousPlatform platform,
  String path,
  String access,
) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.getUrl(
      Uri.parse('${platform.apiBase}$path'),
    );
    _applyApiHeaders(request, platform, access);
    final response = await request.close().timeout(
      const Duration(seconds: 20),
      onTimeout: () => throw const SocketException('gitee API response timeout'),
    );
    final body = await response.transform(utf8.decoder).join().timeout(
      const Duration(seconds: 20),
      onTimeout: () => throw const SocketException('gitee API body timeout'),
    );
    if (response.statusCode != 200) {
      throw GiteeAccountException(
        _apiStatusError(platform, response.statusCode),
      );
    }
    final json = jsonDecode(body);
    if (json is List) {
      // Gitee contents API 对「路径不存在」有时回 200 + []，不是对象。
      throw GiteeAccountException(L10n.tr('bridge-feat.s162'));
    }
    if (json is! Map<String, dynamic>) {
      throw GiteeAccountException(
        _apiError(platform, 'bridge-feat.s163', 'bridge-feat.s211'),
      );
    }
    return json;
  } finally {
    client.close(force: true);
  }
}
