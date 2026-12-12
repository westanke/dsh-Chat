/// 会合服务（bridge「会合服务」面板的客户端半边）。
///
/// 桥把自己当前可达地址（隧道/LAN/虚拟网）用房间密钥加密后写进一个公开的
/// Gitee 仓库文件；这里读回来解密，得到候选地址表。设计约束：
/// - 仓库里只有密文，密钥只在二维码里；即使仓库公开也解不出地址。
/// - 二维码内容是一段 JSON：`{v:1, repo, branch, path, key}`。
/// - 解密参数必须与桥端 `src/host/rendezvous/crypto.ts` 逐字节一致：
///   HKDF-SHA256(ikm=roomKey, salt="dsh-rendezvous-v1", info="room-key")，
///   AAD = `dsh-rendezvous-v1|<seq>`，密文尾部 16 字节是 GCM tag。
/// - 拉取失败绝不阻塞连接：有上次缓存就用缓存，没有就退回主机记录里的老地址。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'hosts.dart';
import '../design/l10n.dart';

/// 二维码里的仓库坐标与房间密钥。
class RendezvousConfig {
  const RendezvousConfig({
    required this.repo,
    required this.branch,
    required this.path,
    required this.roomKey,
    this.login = '',
    this.publicKey = '',
    this.expiresAt,
  });

  /// 形如 `owner/name`。
  final String repo;
  final String branch;

  /// 仓库内文件路径，如 `rooms/<hex>.json`。
  final String path;
  final String roomKey;

  /// 桥登录的 Gitee 账号；非空时客户端必须用同一账号。
  final String login;

  /// 桥的 Ed25519 公钥（base64url）；非空时每次地址更新都要验签。
  final String publicKey;

  /// 配置码过期时间；null 表示旧格式（不带过期）。
  final DateTime? expiresAt;

  bool get isExpired => expiresAt != null && DateTime.now().isAfter(expiresAt!);

  String get rawUrl => 'https://gitee.com/$repo/raw/$branch/$path';

  Map<String, dynamic> toJson() => {
    'v': 1,
    'repo': repo,
    'branch': branch,
    'path': path,
    'key': roomKey,
    'login': login,
    'pub': publicKey,
    if (expiresAt != null) 'expMs': expiresAt!.millisecondsSinceEpoch,
  };

  /// 解析二维码/粘贴文本；不是会合码一律返回 null（调用方继续按 DSH1/短码处理）。
  static RendezvousConfig? tryParse(String raw) {
    final text = raw.trim();
    if (text.startsWith('DSH1:')) return _tryParseCode(text);
    if (!text.startsWith('{')) return null;
    try {
      final j = jsonDecode(text);
      if (j is! Map) return null;
      if (j['v'] != 1) return null;
      final repo = j['repo'];
      final branch = j['branch'];
      final path = j['path'];
      final key = j['key'];
      if (repo is! String ||
          branch is! String ||
          path is! String ||
          key is! String) {
        return null;
      }
      if (!RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(repo)) {
        return null;
      }
      if (branch.isEmpty || path.isEmpty) return null;
      if (!RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(key)) return null;
      final login = j['login'];
      final expiresAt = j['expMs'];
      return RendezvousConfig(
        repo: repo,
        branch: branch,
        path: path,
        roomKey: key,
        login: login is String ? login : '',
        publicKey: j['pub'] is String ? j['pub'] as String : '',
        expiresAt: expiresAt is int
            ? DateTime.fromMillisecondsSinceEpoch(expiresAt)
            : null,
      );
    } on FormatException {
      return null;
    }
  }

  /// `DSH1:` + base64url(JSON)：`{v:1,k:"rdv",repo,branch,path,key,login,exp}`。
  static RendezvousConfig? _tryParseCode(String text) {
    try {
      final raw = base64Url.decode(
        base64Url.normalize(text.substring(5).trim()),
      );
      final j = jsonDecode(utf8.decode(raw));
      if (j is! Map || j['v'] != 1 || j['k'] != 'rdv') return null;
      final repo = j['repo'];
      final branch = j['branch'];
      final path = j['path'];
      final key = j['key'];
      final login = j['login'];
      final pub = j['pub'];
      final exp = j['exp'];
      if (repo is! String ||
          branch is! String ||
          path is! String ||
          key is! String ||
          login is! String ||
          pub is! String) {
        return null;
      }
      if (base64Url.decode(base64Url.normalize(pub)).length != 32) return null;
      if (!RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(repo)) {
        return null;
      }
      if (branch.isEmpty || path.isEmpty) return null;
      if (!RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(key)) return null;
      return RendezvousConfig(
        repo: repo,
        branch: branch,
        path: path,
        roomKey: key,
        login: login,
        publicKey: pub,
        expiresAt: exp is int ? DateTime.fromMillisecondsSinceEpoch(exp) : null,
      );
    } on FormatException {
      return null;
    }
  }
}

/// 解密后的地址快照。
class RendezvousSnapshot {
  const RendezvousSnapshot({
    required this.seq,
    required this.addresses,
    required this.updatedAt,
    this.irohTicket,
  });

  final int seq;
  final List<String> addresses;
  final DateTime updatedAt;

  /// 桥随地址一起上报的 iroh ticket；没开隧道时为 null。
  final String? irohTicket;
}

/// 会合配置与上次结果的本地存储。
///
/// 存明文：里面只有仓库坐标（公开信息）、房间密钥（本机凭证）与地址；
/// 房间密钥本来就等于「能解地址」，和 token 同级别，加密存储收益为负（同 hosts.dart 口径）。
class RendezvousStore {
  RendezvousStore._();

  static const String _configKey = 'dsh.rendezvous';
  static const String _lastKey = 'dsh.rendezvous.last';
  static const String _tokenKey = 'dsh.rendezvous.token';
  static const String _mapKey = 'dsh.rendezvous.map';

  /// 按文件路径索引：一个 Gitee 账号下可能有多台桥，每台一份配置。
  static final Map<String, RendezvousConfig> _configs = {};

  /// 最近导入的那份，兼容旧调用。
  static RendezvousConfig? config;

  /// 私有仓库才需要：Gitee 私人令牌（只存本机 prefs，与房间密钥同级）。
  static String giteeToken = '';
  static int lastSeq = 0;
  static List<String> lastAddresses = const [];
  static DateTime? _lastFetch;

  static Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    _configs.clear();
    final mapRaw = sp.getString(_mapKey);
    if (mapRaw != null) {
      try {
        final j = jsonDecode(mapRaw);
        if (j is Map) {
          for (final entry in j.entries) {
            final cfg = RendezvousConfig.tryParse(jsonEncode(entry.value));
            if (cfg != null) _configs[cfg.path] = cfg;
          }
        }
      } on FormatException {
        _configs.clear();
      }
    }
    final raw = sp.getString(_configKey);
    if (raw != null) {
      try {
        final cfg = RendezvousConfig.tryParse(raw);
        if (cfg != null) {
          _configs.putIfAbsent(cfg.path, () => cfg);
          config = cfg;
        }
      } on FormatException {
        config = null;
      }
    }
    if (config == null && _configs.isNotEmpty) config = _configs.values.last;
    giteeToken = sp.getString(_tokenKey) ?? '';
    final last = sp.getString(_lastKey);
    if (last != null) {
      try {
        final j = jsonDecode(last);
        if (j is Map) {
          lastSeq = (j['seq'] as num?)?.toInt() ?? 0;
          final list = j['addresses'];
          lastAddresses = [
            if (list is List)
              for (final a in list)
                if (a is String) a,
          ];
        }
      } on FormatException {
        lastSeq = 0;
        lastAddresses = const [];
      }
    }
  }

  static Future<void> saveConfig(RendezvousConfig next) async {
    config = next;
    _configs[next.path] = next;
    lastSeq = 0;
    lastAddresses = const [];
    _lastFetch = null;
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_configKey, jsonEncode(next.toJson()));
    await sp.setString(
      _mapKey,
      jsonEncode({for (final e in _configs.entries) e.key: e.value.toJson()}),
    );
    await sp.remove(_lastKey);
  }

  /// 取某台桥的会合配置；路径为空时退回最近导入的那份（老单桥记录）。
  static RendezvousConfig? configFor(String? path) {
    if (path != null && _configs.containsKey(path)) return _configs[path];
    return config;
  }

  static Future<void> saveToken(String token) async {
    giteeToken = token.trim();
    final sp = await SharedPreferences.getInstance();
    if (giteeToken.isEmpty) {
      await sp.remove(_tokenKey);
    } else {
      await sp.setString(_tokenKey, giteeToken);
    }
  }

  static Future<void> clear() async {
    config = null;
    giteeToken = '';
    lastSeq = 0;
    lastAddresses = const [];
    _lastFetch = null;
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_configKey);
    await sp.remove(_lastKey);
    await sp.remove(_tokenKey);
  }

  static Future<void> _saveLast(RendezvousSnapshot snapshot) async {
    lastSeq = snapshot.seq;
    lastAddresses = snapshot.addresses;
    _lastFetch = DateTime.now();
    final sp = await SharedPreferences.getInstance();
    await sp.setString(
      _lastKey,
      jsonEncode({
        'seq': snapshot.seq,
        'addresses': snapshot.addresses,
        'at': snapshot.updatedAt.toIso8601String(),
      }),
    );
  }
}

final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
final _aes = AesGcm.with256bits();

Uint8List _decodeKey(String roomKey) {
  final padded = roomKey.padRight((roomKey.length + 3) & ~3, '=');
  return Uint8List.fromList(base64Url.decode(padded));
}

Future<List<int>> _deriveKey(String roomKey) async {
  final key = await _hkdf.deriveKey(
    secretKey: SecretKey(_decodeKey(roomKey)),
    nonce: utf8.encode('dsh-rendezvous-v1'),
    info: utf8.encode('room-key'),
  );
  return key.bytes;
}

/// 拉取、验签（GCM）并解出地址表；网络/格式错误抛 [RendezvousException]。
/// 私有仓库的 API 取文件地址（公开仓库走 `raw`，不需要令牌）。
Uri _apiUrl(RendezvousConfig config) {
  final path = config.path.split('/').map(Uri.encodeComponent).join('/');
  return Uri.parse(
    'https://gitee.com/api/v5/repos/${config.repo}/contents/$path?ref=${Uri.encodeComponent(config.branch)}',
  );
}

/// Gitee contents API 的响应 → 会合信封（`content` 是 base64，可能带换行）。
Map<dynamic, dynamic> decodeContentsEnvelope(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) throw RendezvousException(L10n.tr('bridge-net.s108'));
  final content = decoded['content'];
  if (content is! String) throw RendezvousException(L10n.tr('bridge-net.s109'));
  final clean = content.replaceAll(RegExp(r'\s'), '');
  final bytes = base64.decode(clean.padRight((clean.length + 3) & ~3, '='));
  final envelope = jsonDecode(utf8.decode(bytes));
  if (envelope is! Map) throw RendezvousException(L10n.tr('bridge-net.s110'));
  return envelope;
}

/// 校验令牌登录的 Gitee 账号与桥的账号一致（用户要求「必须同一个账号」）。
Future<void> verifyRendezvousAccount(
  RendezvousConfig config, {
  required String token,
  Duration timeout = const Duration(seconds: 8),
  http.Client? client,
}) async {
  if (token.trim().isEmpty || config.login.isEmpty) return;
  final owned = client == null;
  final http.Client httpClient = client ?? http.Client();
  try {
    final res = await httpClient
        .get(
          Uri.parse('https://gitee.com/api/v5/user'),
          headers: {'authorization': 'token ${token.trim()}'},
        )
        .timeout(timeout);
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw RendezvousException(L10n.tr('bridge-net.s111'));
    }
    if (res.statusCode != 200) {
      throw RendezvousException(
        L10n.tr('bridge-net.s112', {'status': res.statusCode}),
      );
    }
    final body = jsonDecode(res.body);
    final login = body is Map ? body['login'] : null;
    if (login is! String || login.isEmpty) {
      throw RendezvousException(L10n.tr('bridge-net.s113'));
    }
    if (login != config.login) {
      throw RendezvousException(
        L10n.tr('bridge-net.s114', {'login': config.login}),
      );
    }
  } on TimeoutException {
    throw RendezvousException(L10n.tr('bridge-net.s115'));
  } finally {
    if (owned) httpClient.close();
  }
}

Future<RendezvousSnapshot> fetchSnapshot(
  RendezvousConfig config, {
  String token = '',
  Duration timeout = const Duration(seconds: 8),
  http.Client? client,
}) async {
  final owned = client == null;
  final httpClient = client ?? http.Client();
  final auth = token.trim().isEmpty ? '' : token.trim();
  try {
    final response = await httpClient
        .get(
          auth.isEmpty ? Uri.parse(config.rawUrl) : _apiUrl(config),
          headers: {
            'accept': 'application/json',
            if (auth.isNotEmpty) 'authorization': 'token $auth',
          },
        )
        .timeout(timeout);
    // 桥建会合仓库时固定用私有仓库（bridge `service.ts` completeLogin），
    // 无令牌走 raw 地址会 404/403，直接把原因说清楚。
    if (response.statusCode == 401 ||
        response.statusCode == 403 ||
        (auth.isEmpty && response.statusCode == 404)) {
      throw RendezvousException(
        auth.isEmpty ? L10n.tr('bridge-net.s116') : L10n.tr('bridge-net.s117'),
      );
    }
    if (response.statusCode != 200) {
      throw RendezvousException(
        L10n.tr('bridge-net.s118', {'status': response.statusCode}),
      );
    }
    final body = utf8.decode(response.bodyBytes);
    final envelope = auth.isEmpty
        ? (jsonDecode(body) as Object?)
        : decodeContentsEnvelope(body) as Object?;
    if (envelope is! Map) throw RendezvousException(L10n.tr('bridge-net.s110'));
    return await decryptEnvelope(config, envelope);
  } on TimeoutException {
    throw RendezvousException(L10n.tr('bridge-net.s119'));
  } on RendezvousException {
    rethrow;
  } on Object catch (e) {
    throw RendezvousException(L10n.tr('bridge-net.s120', {'error': e}));
  } finally {
    if (owned) httpClient.close();
  }
}

/// 解密一段已经解析好的信封（`{v,seq,blob:{iv,ct}}`）。抽出来是为了让单测
/// 能用桥端生成的固定密文做跨语言校验，不依赖网络。
/// 桥的 Ed25519 签名：消息与桥端 `signSnapshot()` 逐字节一致。
Future<void> _verifyBridgeSignature(
  String publicKey,
  int seq,
  String iv,
  String ct,
  String signature,
) async {
  final message = utf8.encode('dsh-rdv-sig-v1|$seq|$iv|$ct');
  final publicBytes = base64Url.decode(base64Url.normalize(publicKey));
  final sigBytes = base64Url.decode(base64Url.normalize(signature));
  final ok = await Ed25519().verify(
    message,
    signature: Signature(
      sigBytes,
      publicKey: SimplePublicKey(publicBytes, type: KeyPairType.ed25519),
    ),
  );
  if (!ok) throw RendezvousException(L10n.tr('bridge-net.s121'));
}

Future<RendezvousSnapshot> decryptEnvelope(
  RendezvousConfig config,
  Map<dynamic, dynamic> envelope,
) async {
  final seq = (envelope['seq'] as num?)?.toInt() ?? 0;
  if (seq <= 0) throw RendezvousException(L10n.tr('bridge-net.s122'));
  final blob = envelope['blob'];
  if (blob is! Map) throw RendezvousException(L10n.tr('bridge-net.s123'));
  final iv = blob['iv'];
  final ct = blob['ct'];
  if (iv is! String || ct is! String) {
    throw RendezvousException(L10n.tr('bridge-net.s124'));
  }
  if (config.publicKey.isNotEmpty) {
    final sig = envelope['sig'];
    if (sig is! String || sig.isEmpty) {
      throw RendezvousException(L10n.tr('bridge-net.s125'));
    }
    await _verifyBridgeSignature(config.publicKey, seq, iv, ct, sig);
  }
  final ivBytes = base64Url.decode(iv.padRight((iv.length + 3) & ~3, '='));
  final ctBytes = base64Url.decode(ct.padRight((ct.length + 3) & ~3, '='));
  if (ivBytes.length != 12 || ctBytes.length < 17) {
    throw RendezvousException(L10n.tr('bridge-net.s126'));
  }
  final mac = Mac(ctBytes.sublist(ctBytes.length - 16));
  final body = Uint8List.sublistView(ctBytes, 0, ctBytes.length - 16);
  final List<int> plain;
  try {
    plain = await _aes.decrypt(
      SecretBox(body, nonce: ivBytes, mac: mac),
      secretKey: SecretKey(await _deriveKey(config.roomKey)),
      aad: utf8.encode('dsh-rendezvous-v1|$seq'),
    );
  } on SecretBoxAuthenticationError {
    throw RendezvousException(L10n.tr('bridge-net.s127'));
  }
  final payload = jsonDecode(utf8.decode(plain));
  if (payload is! Map) throw RendezvousException(L10n.tr('bridge-net.s128'));
  final list = payload['addresses'];
  final addresses = <String>[];
  if (list is List) {
    for (final a in list) {
      if (a is! String) continue;
      final url = a.trim().replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.tryParse(url);
      if (uri == null || uri.host.isEmpty) continue;
      if (uri.scheme != 'http' && uri.scheme != 'https') continue;
      if (!addresses.contains(url)) addresses.add(url);
    }
  }
  if (addresses.isEmpty) throw RendezvousException(L10n.tr('bridge-net.s129'));
  final rawIroh = payload['iroh'];
  final irohTicket = rawIroh is Map
      ? DshHost.cleanTicket(rawIroh['ticket'])
      : null;
  final snapshot = RendezvousSnapshot(
    seq: seq,
    addresses: addresses,
    updatedAt: DateTime.now(),
    irohTicket: irohTicket,
  );
  if (seq >= RendezvousStore.lastSeq) await RendezvousStore._saveLast(snapshot);
  return snapshot;
}

/// 取地址：优先网络（60 秒内复用），失败退回上次缓存；都没有返回空表（**不抛**）。
Future<List<String>> resolveRendezvousAddresses({
  String? path,
  Duration cacheTtl = const Duration(seconds: 60),
}) async {
  final config = RendezvousStore.configFor(path);
  if (config == null) return const [];
  final fetchedAt = RendezvousStore._lastFetch;
  if (fetchedAt != null && DateTime.now().difference(fetchedAt) < cacheTtl) {
    return RendezvousStore.lastAddresses;
  }
  try {
    final snapshot = await fetchSnapshot(
      config,
      token: RendezvousStore.giteeToken,
    );
    return snapshot.addresses;
  } on RendezvousException {
    return RendezvousStore.lastAddresses;
  }
}

String _normalize(String url) => url.trim().replaceAll(RegExp(r'/+$'), '');

/// 连接前用会合地址刷新主机记录的候选表；没有会合配置或拉不到时原样返回。
///
/// 合并规则：会合地址排在前面（它们是桥**此刻**的真相），老候选留在后面兜底；
/// 老 baseUrl 仍在新表里就保留它，否则换成第一条。
Future<DshHost> applyRendezvous(DshHost host) async {
  final addresses = await resolveRendezvousAddresses(path: host.rendezvousPath);
  if (addresses.isEmpty) return host;
  // 合并规则见 mergeEndpointTable：会合地址是桥此刻的真相，优先；
  // 旧的隧道域名（桥一重启就换）与 iroh 回环地址不再留着拖慢重连。
  final merged = mergeEndpointTable(
    addresses,
    host.candidates,
    keep: host.baseUrl,
  );
  final base = _normalize(host.baseUrl);
  return host.copyWith(
    baseUrl: merged.contains(base)
        ? base
        : (merged.isEmpty ? host.baseUrl : merged.first),
    endpoints: merged,
  );
}

class RendezvousException implements Exception {
  RendezvousException(this.message);

  final String message;

  @override
  String toString() => message;
}
