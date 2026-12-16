import 'dart:convert';

import 'package:dshchat/bridge/hosts.dart';
import 'package:cryptography/cryptography.dart';
import 'package:dshchat/bridge/rendezvous.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 桥端 `src/host/rendezvous/crypto.ts` 生成的固定密文（node crypto：
/// HKDF-SHA256(salt=dsh-rendezvous-v1, info=room-key) → AES-256-GCM，
/// AAD=dsh-rendezvous-v1|7）。Dart 侧必须逐字节解出同一份载荷——
/// 这是跨语言契约唯一的机检点，改任一侧参数都会让这条测试红。
const _envelope = {
  'v': 1,
  'seq': 7,
  'blob': {
    'iv': 'pVvcpyVvcewlQcmk',
    'ct': 'K1qRoHZ9fMkpkZw3imm_4_07ZPhdux-47Y1b2ISBZtkblTniqMrahV7ozKL9SvNNPkZpyonpBVAA-FR6BfRn9R5aa3bWpXxcZHea99lNgMRnbCMC_-we_2i24w-szwYoh_M8f5hUEikpqWbmuOVIxS5pgO8bvWCFvgw6tP_oKT-8TJxjouqo3TQBdLbVWp-oOB1ZWTCdXNmFULVtXPEjMHgL4yF1GLb9DuNbU3SDM04DIyD7nGQ4b4Lxk1lUXkZyiv6W6geSSMU',
  },
};

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RendezvousStore.config = null;
    RendezvousStore.lastSeq = 0;
    RendezvousStore.lastAddresses = const [];
  });

  test('二维码 JSON 往返，坏数据一律拒绝', () {
    const raw =
        '{"v":1,"repo":"westanke/dsh-rendezvous","branch":"master",'
        '"path":"rooms/abc.json","key":"bagz8oHHXyaiTSa1cw2VlQ"}';
    final config = RendezvousConfig.tryParse(raw);
    expect(config, isNotNull);
    expect(
      config!.rawUrl,
      'https://gitee.com/westanke/dsh-rendezvous/raw/master/rooms/abc.json',
    );
    expect(
      RendezvousConfig.tryParse(jsonEncode(config.toJson()))!.roomKey,
      config.roomKey,
    );
    expect(RendezvousConfig.tryParse('DSH1:abc'), isNull);
    expect(RendezvousConfig.tryParse('http://x#abcd'), isNull);
    expect(
      RendezvousConfig.tryParse(
        '{"v":1,"repo":"o/n","branch":"m","path":"p","key":"short"}',
      ),
      isNull,
    );
    expect(
      RendezvousConfig.tryParse(
        '{"v":1,"repo":"no-slash","branch":"m","path":"p",'
        '"key":"bagz8oHHXyaiTSa1cw2VlQ"}',
      ),
      isNull,
    );
  });

  test('解密桥端生成的密文（跨语言契约）', () async {
    const config = RendezvousConfig(
      repo: 'westanke/dsh-rendezvous',
      branch: 'master',
      path: 'rooms/abc.json',
      roomKey: 'bagz8oHHXyaiTSa1cw2VlQ',
    );
    final snapshot = await decryptEnvelope(config, _envelope);
    expect(snapshot.seq, 7);
    expect(snapshot.addresses, [
      'https://abc.trycloudflare.com',
      'http://192.168.1.10:3090',
    ]);
    expect(RendezvousStore.lastSeq, 7);
    expect(RendezvousStore.lastAddresses.length, 2);
  });

  test('换密钥或改密文一个字节都解不开', () async {
    const config = RendezvousConfig(
      repo: 'westanke/dsh-rendezvous',
      branch: 'master',
      path: 'rooms/abc.json',
      roomKey: 'bagz8oHHXyaiTSa1cw2VlQ',
    );
    final ct = (_envelope['blob'] as Map)['ct'] as String;
    final tampered = StringBuffer();
    tampered.write(ct[0] == 'A' ? 'B' : 'A');
    tampered.write(ct.substring(1));
    final bad = {
      'v': 1,
      'seq': 7,
      'blob': {
        'iv': (_envelope['blob'] as Map)['iv'],
        'ct': tampered.toString(),
      },
    };
    expect(
      () => decryptEnvelope(config, bad),
      throwsA(isA<RendezvousException>()),
    );
    const wrongKey = RendezvousConfig(
      repo: 'westanke/dsh-rendezvous',
      branch: 'master',
      path: 'rooms/abc.json',
      roomKey: 'DHnnXQaXSgMaICHSn-DLRw',
    );
    expect(
      () => decryptEnvelope(wrongKey, _envelope),
      throwsA(isA<RendezvousException>()),
    );
  });

  test('私有仓库：带令牌走 contents API，403 明确提示令牌', () async {
    const config = RendezvousConfig(
      repo: 'westanke/dsh-rendezvous',
      branch: 'master',
      path: 'rooms/abc.json',
      roomKey: 'bagz8oHHXyaiTSa1cw2VlQ',
    );
    final envelopeJson = jsonEncode(_envelope);
    final client = MockClient((request) async {
      expect(
        request.url.path,
        '/api/v5/repos/westanke/dsh-rendezvous/contents/rooms/abc.json',
      );
      expect(request.url.queryParameters['ref'], 'master');
      expect(request.headers['authorization'], 'token gt');
      return http.Response(
        jsonEncode({'content': base64Encode(utf8.encode(envelopeJson))}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final snapshot = await fetchSnapshot(config, token: 'gt', client: client);
    expect(snapshot.seq, 7);
    expect(snapshot.addresses.first, 'https://abc.trycloudflare.com');

    final denied = MockClient((_) async => http.Response('{}', 403));
    expect(
      () => fetchSnapshot(config, token: 'gt', client: denied),
      throwsA(
        isA<RendezvousException>().having(
          (e) => e.message,
          'message',
          contains('令牌无效'),
        ),
      ),
    );
  });

  test('contents API 的 base64 带换行也能解', () {
    final body = jsonEncode({
      'content': base64Encode(utf8.encode(jsonEncode(_envelope)))
          .replaceAllMapped(RegExp(r'.{20}'), (m) => '${m[0]}\n'),
    });
    final envelope = decodeContentsEnvelope(body);
    expect(envelope['seq'], 7);
  });

  test('没有会合配置时 applyRendezvous 原样返回', () async {
    const host = DshHost(
      id: 'h1',
      displayName: 'DSH Bridge',
      baseUrl: 'http://192.168.1.10:3090',
      token: 't',
      lastUsedAt: 0,
      endpoints: ['http://192.168.1.10:3090'],
    );
    final same = await applyRendezvous(host);
    expect(same.baseUrl, host.baseUrl);
    expect(same.endpoints, host.endpoints);
  });

  test('DSH1 配置码解析与过期标记', () async {
    Map<String, dynamic> body({required int exp, String login = 'westanke'}) => {
      'v': 1,
      'k': 'rdv',
      'repo': 'westanke/dsh-rendezvous',
      'branch': 'master',
      'path': 'rendezvous.json',
      'key': 'bagz8oHHXyaiTSa1cw2VlQ',
      'login': login,
      'pub': 'Fv411hGnd4vwkjXMw0X6X8GJbDv9UyKJpuBJS1p0WSo',
      'exp': exp,
    };
    String encode(Map<String, dynamic> m) =>
        'DSH1:${base64Url.encode(utf8.encode(jsonEncode(m)))}';

    final future = DateTime.now()
        .add(const Duration(hours: 1))
        .millisecondsSinceEpoch;
    final config = RendezvousConfig.tryParse(encode(body(exp: future)));
    expect(config, isNotNull);
    expect(config!.path, 'rendezvous.json');
    expect(config.login, 'westanke');
    expect(config.isExpired, isFalse);

    final expired = RendezvousConfig.tryParse(encode(body(
      exp: DateTime.now().subtract(const Duration(minutes: 1))
          .millisecondsSinceEpoch,
    )));
    expect(expired!.isExpired, isTrue);
  });

  test('同一账号多台桥：按文件路径各存各的配置', () async {
    RendezvousConfig cfg(String path) => RendezvousConfig(
      repo: 'westanke/dsh-rendezvous',
      branch: 'master',
      path: path,
      roomKey: 'bagz8oHHXyaiTSa1cw2VlQ',
      login: 'westanke',
    );
    await RendezvousStore.saveConfig(cfg('devices/aaaaaaaaaaaa.json'));
    await RendezvousStore.saveConfig(cfg('devices/bbbbbbbbbbbb.json'));
    expect(
      RendezvousStore.configFor('devices/aaaaaaaaaaaa.json')!.path,
      'devices/aaaaaaaaaaaa.json',
    );
    expect(
      RendezvousStore.configFor('devices/bbbbbbbbbbbb.json')!.path,
      'devices/bbbbbbbbbbbb.json',
    );
  });

  test('签名地址包：桥公钥验签，改签名/换桥都拒绝', () async {
    const pub = 'Fv411hGnd4vwkjXMw0X6X8GJbDv9UyKJpuBJS1p0WSo';
    final envelope = <String, dynamic>{
      'v': 1,
      'seq': 7,
      'blob': {
        'v': 1,
        'alg': 'A256GCM',
        'iv': 'ipYGBFmoLdVRCFvd',
        'ct':
            'kJmcJCZBzL3pwADT4i880f1AAk7lZBS767-p7kfDNZ22YFLjj7TCnwitKeMgi8ZY9hR8jznd1wOxNobmaJQhrU2ef6hwhOTvE7jMkhxuKxt__sdhovtOEbaUa9EO3p-04m3aWG-pfdcUN068xkH_ES2avbubmEye5W1cP2fP4-JE4xteqcBMpGZnBvM33NBjOwJXB8KCAUnjzOveq7arZqhKOJTXwzzvIERUqsTb0xf70h2SgKc3UxIiqRPzXWgHlSA',
      },
      'sig':
          '9GeAg2jS5hahTukaLiC92Q-2mA6by3xpdQwxGwyqAwlB1j-JkJ4Wxp7LIP25WVGiRpxNc5-1gmPnaqpYrFClAw',
    };
    final config = RendezvousConfig(
      repo: 'westanke/dsh-rendezvous',
      branch: 'master',
      path: 'devices/aaaaaaaaaaaa.json',
      roomKey: 'bagz8oHHXyaiTSa1cw2VlQ',
      login: 'westanke',
      publicKey: pub,
    );
    final snapshot = await decryptEnvelope(config, envelope);
    expect(snapshot.seq, 7);
    expect(snapshot.addresses.first, 'https://abc.trycloudflare.com');

    final sig = envelope['sig'] as String;
    final badSig = {...envelope, 'sig': 'AAAA${sig.substring(4)}'};
    expect(
      () => decryptEnvelope(config, badSig),
      throwsA(isA<RendezvousException>()),
    );

    final otherPub = RendezvousConfig(
      repo: config.repo,
      branch: config.branch,
      path: config.path,
      roomKey: config.roomKey,
      login: config.login,
      publicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
    );
    expect(
      () => decryptEnvelope(otherPub, envelope),
      throwsA(isA<RendezvousException>()),
    );
  });

  test('iroh ticket 随载荷下发：有则落进 snapshot，没有则不填', () async {
    const cfg = RendezvousConfig(
      repo: 'westanke/dsh-rendezvous',
      branch: 'master',
      path: 'rooms/abc.json',
      roomKey: 'DHnnXQaXSgMaICHSn-DLRw',
    );
    final withIroh = await _seal(cfg.roomKey, 9, {
      'addresses': ['https://abc.trycloudflare.com'],
      'iroh': {'ticket': '  endpointaTESTTICKET  ', 'relayMode': 'ap'},
    });
    final snap = await decryptEnvelope(cfg, withIroh);
    expect(snap.irohTicket, 'endpointaTESTTICKET');

    final withoutIroh = await _seal(cfg.roomKey, 10, {
      'addresses': ['https://abc.trycloudflare.com'],
    });
    expect((await decryptEnvelope(cfg, withoutIroh)).irohTicket, isNull);

    final emptyTicket = await _seal(cfg.roomKey, 11, {
      'addresses': ['https://abc.trycloudflare.com'],
      'iroh': {'ticket': '   '},
    });
    expect((await decryptEnvelope(cfg, emptyTicket)).irohTicket, isNull);
  });

  test('三平台 p 字段：缺省 gitee，未知值回落 gitee', () {
    RendezvousConfig cfg(String? p, {bool code = false}) {
      final m = <String, dynamic>{
        'v': 1,
        'k': 'rdv',
        'repo': 'westanke/dsh-rendezvous',
        'branch': 'master',
        'path': 'rooms/abc.json',
        'key': 'bagz8oHHXyaiTSa1cw2VlQ',
        'login': 'westanke',
        'pub': 'Fv411hGnd4vwkjXMw0X6X8GJbDv9UyKJpuBJS1p0WSo',
        'p': ?p,
      };
      final raw = code
          ? 'DSH1:${base64Url.encode(utf8.encode(jsonEncode(m)))}'
          : jsonEncode(m);
      return RendezvousConfig.tryParse(raw)!;
    }

    // 老配置码没有 p：必须照旧按 gitee 走。
    expect(cfg(null).platform, RendezvousPlatform.gitee);
    expect(cfg('github').platform, RendezvousPlatform.github);
    expect(cfg('atomgit', code: true).platform, RendezvousPlatform.atomgit);
    expect(cfg('unknown').platform, RendezvousPlatform.gitee);
    expect(
      cfg('github').rawUrl,
      'https://raw.githubusercontent.com/westanke/dsh-rendezvous/master/rooms/abc.json',
    );
    expect(
      cfg('atomgit').rawUrl,
      'https://atomgit.com/westanke/dsh-rendezvous/raw/master/rooms/abc.json',
    );
    expect(cfg('github').toJson()['p'], 'github');
  });

  test('GitHub/AtomGit 走各自 contents API 与 Bearer 鉴权', () async {
    final envelopeJson = jsonEncode(_envelope);
    Future<void> check(
      RendezvousPlatform platform, {
      required String host,
      required String pathPrefix,
      required String authorization,
      required String accept,
    }) async {
      final withPlatform = RendezvousConfig(
        repo: 'westanke/dsh-rendezvous',
        branch: 'master',
        path: 'rooms/abc.json',
        roomKey: 'bagz8oHHXyaiTSa1cw2VlQ',
        platform: platform,
      );
      final client = MockClient((request) async {
        expect(request.url.host, host);
        expect(
          request.url.path,
          '$pathPrefix/repos/westanke/dsh-rendezvous/contents/rooms/abc.json',
        );
        expect(request.url.queryParameters['ref'], 'master');
        expect(request.headers['authorization'], authorization);
        expect(request.headers['accept'], accept);
        return http.Response(
          jsonEncode({'content': base64Encode(utf8.encode(envelopeJson))}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      expect((await fetchSnapshot(withPlatform, token: 'gt', client: client)).seq, 7);
    }

    await check(
      RendezvousPlatform.github,
      host: 'api.github.com',
      pathPrefix: '',
      authorization: 'Bearer gt',
      accept: 'application/vnd.github+json',
    );
    await check(
      RendezvousPlatform.atomgit,
      host: 'api.atomgit.com',
      pathPrefix: '/api/v5',
      authorization: 'Bearer gt',
      accept: 'application/json',
    );
  });

  test('GitHub 没令牌也走 contents API，不碰 raw 地址', () async {
    const config = RendezvousConfig(
      repo: 'westanke/dsh-rendezvous',
      branch: 'master',
      path: 'rooms/abc.json',
      roomKey: 'bagz8oHHXyaiTSa1cw2VlQ',
      platform: RendezvousPlatform.github,
    );
    final client = MockClient((request) async {
      expect(request.url.host, 'api.github.com');
      expect(request.headers.containsKey('authorization'), isFalse);
      return http.Response(
        jsonEncode({'content': base64Encode(utf8.encode(jsonEncode(_envelope)))}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    expect((await fetchSnapshot(config, client: client)).seq, 7);
  });
}

/// 按桥端同样的参数封一个信封：HKDF-SHA256(salt=dsh-rendezvous-v1, info=room-key)
/// → AES-256-GCM，AAD=`dsh-rendezvous-v1|<seq>`。写入方向也靠它对上跨语言契约。
Future<Map<String, dynamic>> _seal(
  String roomKey,
  int seq,
  Map<String, dynamic> payload,
) async {
  final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  final padded = roomKey.padRight((roomKey.length + 3) & ~3, '=');
  final key = await hkdf.deriveKey(
    secretKey: SecretKey(base64Url.decode(padded)),
    nonce: utf8.encode('dsh-rendezvous-v1'),
    info: utf8.encode('room-key'),
  );
  final aes = AesGcm.with256bits();
  final box = await aes.encrypt(
    utf8.encode(jsonEncode(payload)),
    secretKey: key,
    nonce: aes.newNonce(),
    aad: utf8.encode('dsh-rendezvous-v1|$seq'),
  );
  final ct = base64Url
      .encode([...box.cipherText, ...box.mac.bytes])
      .replaceAll('=', '');
  return {
    'v': 1,
    'seq': seq,
    'blob': {
      'iv': base64Url.encode(box.nonce).replaceAll('=', ''),
      'ct': ct,
    },
  };
}
