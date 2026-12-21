// IKX5KQ：DSH1 endpoints 变成候选列表后的探活/择优/换地址。
import 'dart:convert';
import 'dart:io';

import 'package:dshchat/bridge/endpoint_select.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/host_connect.dart';
import 'package:dshchat/bridge/hosts.dart';
import 'package:flutter_test/flutter_test.dart';

EndpointProbe _ok(String url, int ms) =>
    EndpointProbe(baseUrl: url, ok: true, latencyMs: ms);

EndpointProbe _bad(String url) =>
    EndpointProbe(baseUrl: url, ok: false, error: '连不上');

String _dsh1(Map<String, dynamic> obj) {
  final b = base64Url.encode(utf8.encode(jsonEncode(obj))).replaceAll('=', '');
  return 'DSH1:$b';
}

void main() {
  group('地址分类', () {
    test('私有网段/回环/.local 算 LAN', () {
      for (final h in [
        '192.168.1.10',
        '10.1.2.3',
        '172.16.0.9',
        '172.31.255.1',
        '100.64.3.4',
        '127.0.0.1',
        'my-box.local',
        '[fd00::1]',
        'fd00::1',
        '::1',
        'fe80::1',
      ]) {
        expect(isPrivateHost(h), isTrue, reason: h);
      }
      expect(isPrivateHost('47.100.1.1'), isFalse);
      expect(isPrivateHost('172.32.0.1'), isFalse);
      expect(isPrivateHost('2001:db8:8884:c780::2'), isFalse);
      expect(isPrivateHost('2001:db8::1'), isFalse);
    });

    test('隧道域名归 tunnel，普通公网归 other', () {
      expect(
        classifyEndpoint('https://abc-def.trycloudflare.com'),
        EndpointKind.tunnel,
      );
      // 华为 DevBridge 单独一档、排在所有档位最后（托底）。
      expect(
        classifyEndpoint('https://47aned2d-52634.devbridge-s2.hwtunnel.com'),
        EndpointKind.devbridge,
      );
      expect(classifyEndpoint('http://192.168.1.5:3090'), EndpointKind.lan);
      // 虚拟网（100.64/10，Tailscale 之类）单独一档，排在隧道前面。
      expect(
        classifyEndpoint('http://100.64.0.1:3090'),
        EndpointKind.virtualNet,
      );
      expect(classifyEndpoint('http://example.com:3090'), EndpointKind.other);
      // IPv6（ULA/link-local/全球单播）统一成 ipv6 一档，排在局域网与虚拟网之间。
      expect(classifyEndpoint('http://[fd00::1]:3090'), EndpointKind.ipv6);
      expect(classifyEndpoint('http://[::1]:3090'), EndpointKind.ipv6);
      expect(classifyEndpoint('http://[2001:db8:8884:c780::2]:3090'), EndpointKind.ipv6);
    });
  });

  group('虚拟网能力合成（鸿蒙 vpn-tun 枚举不到的回归）', () {
    test('网卡没扫到 100.64，但比扬云连上给了 tunnelIp → 仍有虚拟网能力', () {
      expect(combineVirtualNetSignal(false, '100.64.0.45'), isTrue);
      expect(combineVirtualNetSignal(false, '100.127.255.1'), isTrue);
    });

    test('比扬云未连/非虚拟网地址时，不凭空造出虚拟网能力', () {
      expect(combineVirtualNetSignal(false, ''), isFalse);
      expect(combineVirtualNetSignal(false, '192.168.1.5'), isFalse);
      expect(combineVirtualNetSignal(false, '8.156.75.62'), isFalse);
    });

    test('网卡已扫到虚拟网时，恒为 true（不改变原行为）', () {
      expect(combineVirtualNetSignal(true, ''), isTrue);
      expect(combineVirtualNetSignal(true, '100.64.0.45'), isTrue);
    });
  });

  group('择优排序', () {
    test('局域网优先：即使比隧道慢也先走局域网', () {
      final picked = pickEndpoint([
        _ok('https://x.trycloudflare.com', 300),
        _ok('http://192.168.1.5:3090', 40),
      ]);
      expect(picked, 'http://192.168.1.5:3090');
    });

    test('华为 DevBridge 排最后作托底，但仍可在只剩它时选中', () {
      expect(
        pickEndpoint([
          _ok('https://x.devbridge-s2.hwtunnel.com', 10),
          _ok('http://example.com:3090', 200),
        ]),
        'http://example.com:3090',
      );
      expect(
        pickEndpoint([_ok('https://x.devbridge-s2.hwtunnel.com', 10)]),
        'https://x.devbridge-s2.hwtunnel.com',
      );
    });

    test('华为地址仍按慢链路隧道对待（宽超时、探活、不落库）', () {
      expect(isTunnelLike('https://x.devbridge-s2.hwtunnel.com'), isTrue);
      expect(isTunnelLike('https://x.trycloudflare.com'), isTrue);
      expect(isTunnelLike('http://192.168.1.5:3090'), isFalse);
    });

    test('慢链路隧道探活超时放宽，直连保持短超时（iroh 冷启动不被误判）', () {
      expect(probeTimeoutFor('http://192.168.1.5:3090'), kEndpointProbeTimeout);
      expect(
        probeTimeoutFor('http://[2001:db8:8884:c780::2]:3090'),
        kEndpointProbeTimeout,
      );
      expect(probeTimeoutFor('http://100.64.1.2:3090'), kEndpointProbeTimeout);
      expect(
        probeTimeoutFor('https://x.trycloudflare.com'),
        kTunnelProbeTimeout,
      );
      expect(
        probeTimeoutFor('https://x.devbridge-s2.hwtunnel.com'),
        kTunnelProbeTimeout,
      );
      expect(kTunnelProbeTimeout, greaterThan(kEndpointProbeTimeout));
    });

    test('IPv6 直连排在虚拟网（VPN）与隧道之前（能省就省钱）', () {
      expect(
        pickEndpoint([
          _ok('https://x.trycloudflare.com', 30),
          _ok('http://[2001:db8:8884:c780::2]:3090', 80),
        ]),
        'http://[2001:db8:8884:c780::2]:3090',
      );
      expect(
        pickEndpoint([
          _ok('http://[2001:db8:8884:c780::2]:3090', 300),
          _ok('http://100.64.1.2:3090', 30),
        ]),
        'http://[2001:db8:8884:c780::2]:3090',
        reason: '能直连就优先于 VPN，省掉隧道/VPN 费用，不受延迟高低影响',
      );
    });

    test('本机能力过滤：无 Wi-Fi 不探 LAN、无虚拟网不探 100.64、无 IPv6 不探 v6', () {
      const none = ClientNetworkCapabilities.empty;
      const wifi = ClientNetworkCapabilities(
        hasLanInterface: true,
        lanSubnets: {'192.168.1'},
        hasVirtualNet: false,
        hasIpv6: false,
      );
      const full = ClientNetworkCapabilities(
        hasLanInterface: true,
        lanSubnets: {'192.168.1'},
        hasVirtualNet: true,
        hasIpv6: true,
      );
      final all = [
        'https://x.trycloudflare.com',
        'http://192.168.1.5:3090',
        'http://100.64.1.2:3090',
        'http://[2001:db8:8884:c780::2]:3090',
      ];
      expect(none.filter(all), ['https://x.trycloudflare.com']);
      expect(wifi.filter(all), ['https://x.trycloudflare.com', 'http://192.168.1.5:3090']);
      expect(full.filter(all), all);
      // 同是私有 IPv4 但不同 /24：本机在 192.168.2，走不到 192.168.1。
      const otherSubnet = ClientNetworkCapabilities(
        hasLanInterface: true,
        lanSubnets: {'192.168.2'},
        hasVirtualNet: false,
        hasIpv6: false,
      );
      expect(otherSubnet.filter(all), ['https://x.trycloudflare.com']);
    });

    test('过滤后一条不剩时保留原表，不把用户堵死', () {
      const none = ClientNetworkCapabilities.empty;
      expect(none.filter(['http://192.168.1.5:3090']), ['http://192.168.1.5:3090']);
    });

    test('档位优先：虚拟网排在隧道前，局域网排在虚拟网前', () {
      expect(
        pickEndpoint([
          _ok('https://x.trycloudflare.com', 60),
          _ok('http://100.64.0.1:3090', 200),
        ]),
        'http://100.64.0.1:3090',
      );
      expect(
        pickEndpoint([
          _ok('http://100.64.0.1:3090', 20),
          _ok('http://192.168.1.5:3090', 300),
        ]),
        'http://192.168.1.5:3090',
      );
      // 旧口径「LAN 慢就绕隧道」已被取代：同一份码在家就该走局域网。
      expect(
        pickEndpoint([
          _ok('https://x.trycloudflare.com', 300),
          _ok('http://192.168.1.5:3090', 900),
        ]),
        'http://192.168.1.5:3090',
      );
    });

    test('并列延迟时上次成功的地址优先', () {
      final picked = pickEndpoint(
        [
          _ok('https://x.trycloudflare.com', 100),
          _ok('http://10.0.0.2:3090', 100),
        ],
        preferred: 'https://x.trycloudflare.com',
      );
      // LAN 并列也在 LAN 门槛内，先按 LAN 优先；这里用两条隧道验证并列。
      expect(picked, 'http://10.0.0.2:3090');
      final tunnels = [
        _ok('https://a.trycloudflare.com', 120),
        _ok('https://b.trycloudflare.com', 120),
      ];
      expect(
        pickEndpoint(tunnels, preferred: 'https://b.trycloudflare.com'),
        'https://b.trycloudflare.com',
      );
    });

    test('全部不可达返回 null', () {
      expect(
        pickEndpoint([_bad('http://192.168.1.5:3090'),
          _bad('https://x.trycloudflare.com')]),
        isNull,
      );
    });

    test('normalizeEndpoints 去重保序、去尾斜杠', () {
      expect(
        normalizeEndpoints([
          'https://a/',
          ' http://b ',
          'https://a',
          '',
        ]),
        ['https://a', 'http://b'],
      );
    });
  });

  group('探活', () {
    test('healthz 200 → ok 且带延迟', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) {
        req.response.statusCode = 200;
        req.response.write('{"ok":true}');
        req.response.close();
      });
      final base = 'http://127.0.0.1:${server.port}';
      final probe = await probeEndpoint(base, timeout: const Duration(seconds: 2));
      expect(probe.ok, isTrue);
      expect(probe.latencyMs, isNotNull);
      await server.close(force: true);
    });

    test('5xx → 不可达（原因非空）', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) {
        req.response.statusCode = 500;
        req.response.close();
      });
      final base = 'http://127.0.0.1:${server.port}';
      final probe = await probeEndpoint(base, timeout: const Duration(seconds: 2));
      expect(probe.ok, isFalse);
      expect(probe.error, contains('500'));
      await server.close(force: true);
    });

    test('selectEndpoint 全失败也返回逐条原因', () async {
      final servers = <HttpServer>[];
      final urls = <String>[];
      for (var i = 0; i < 2; i++) {
        final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        s.listen((req) {
          req.response.statusCode = 503;
          req.response.close();
        });
        servers.add(s);
        urls.add('http://127.0.0.1:${s.port}');
      }
      final sel = await selectEndpoint(
        urls,
        timeout: const Duration(seconds: 2),
      );
      expect(sel.chosen, isNull);
      expect(sel.probes, hasLength(2));
      expect(sel.note, contains('都不通'));
      for (final s in servers) {
        await s.close(force: true);
      }
    });
  });

  group('DSH1 解码保留全部候选', () {
    test('endpoints 隧道在前 + LAN，全部留在 DshHost', () {
      final text = _dsh1({
        'displayName': '家里电脑',
        'token': 'tok-1',
        'endpoints': [
          {'baseUrl': 'https://abc.trycloudflare.com/api/v1'},
          {'baseUrl': 'http://192.168.1.5:3090/'},
          {'baseUrl': 'http://100.64.0.7:3090'},
        ],
      });
      final host = decodeDsh1(text);
      expect(host, isNotNull);
      expect(host!.baseUrl, 'https://abc.trycloudflare.com');
      expect(host.candidates, [
        'https://abc.trycloudflare.com',
        'http://192.168.1.5:3090',
        'http://100.64.0.7:3090',
      ]);
      expect(host.preferredEndpoint, 'https://abc.trycloudflare.com');
      expect(host.token, 'tok-1');
      expect(host.id, DshHost.stableId('https://abc.trycloudflare.com'));
    });

    test('老码只有一条地址：候选表就一条，行为不变', () {
      final text = _dsh1({
        'endpoints': [
          {'baseUrl': 'http://192.168.1.10:3090'},
        ],
      });
      final host = decodeDsh1(text)!;
      expect(host.candidates, ['http://192.168.1.10:3090']);
      expect(host.baseUrl, 'http://192.168.1.10:3090');
    });

    test('toJson/fromJson 往返保留 endpoints 与 preferredEndpoint', () {
      const h = DshHost(
        id: 'x',
        displayName: 'd',
        baseUrl: 'https://a.trycloudflare.com',
        lastUsedAt: 7,
        endpoints: ['https://a.trycloudflare.com', 'http://10.0.0.2:3090'],
        preferredEndpoint: 'http://10.0.0.2:3090',
      );
      final back = DshHost.fromJson(h.toJson());
      expect(back.endpoints, h.endpoints);
      expect(back.preferredEndpoint, 'http://10.0.0.2:3090');
      expect(back.candidates.first, 'https://a.trycloudflare.com');
    });
  });

  group('网关换地址', () {
    test('rotateEndpoint 按候选表循环，单地址不换', () {
      final gw = GatewayClient(baseUrl: 'http://a')
        ..setEndpointCandidates(['http://a', 'https://b', 'http://c']);
      expect(gw.baseUrl, 'http://a');
      expect(gw.rotateEndpoint(), isTrue);
      expect(gw.baseUrl, 'https://b');
      expect(gw.rotateEndpoint(), isTrue);
      expect(gw.baseUrl, 'http://c');
      expect(gw.rotateEndpoint(), isTrue);
      expect(gw.baseUrl, 'http://a');
      gw.dispose();

      final single = GatewayClient(baseUrl: 'http://only');
      expect(single.rotateEndpoint(), isFalse);
      expect(single.baseUrl, 'http://only');
      single.dispose();
    });

    test('setEndpointCandidates：当前地址不在表里就以表首为准', () {
      final gw = GatewayClient(baseUrl: 'http://old')
        ..setEndpointCandidates(['https://new1', 'https://new2']);
      expect(gw.baseUrl, 'https://new1');
      expect(gw.endpointCandidates, ['https://new1', 'https://new2']);
      gw.dispose();
    });
  });

  group('connectHost 前置校验', () {
    test('隧道放宽到 20s/15s，局域网保持 10s/8s', () {
      final tunnel = timeoutsFor('https://x.trycloudflare.com');
      expect(tunnel.connect, const Duration(seconds: 20));
      expect(tunnel.hello, const Duration(seconds: 15));
      final lan = timeoutsFor('http://192.168.1.9:3090');
      expect(lan.connect, const Duration(seconds: 10));
      expect(lan.hello, const Duration(seconds: 8));
    });

    test('单条隧道地址也要探活；单条局域网不探（省一个 RTT）', () {
      expect(shouldProbeCandidates(['https://a.trycloudflare.com']), isTrue);
      expect(shouldProbeCandidates(['http://192.168.1.9:3090']), isFalse);
      expect(
        shouldProbeCandidates(['http://192.168.1.9:3090', 'https://b.trycloudflare.com']),
        isTrue,
      );
      expect(shouldProbeCandidates(const []), isFalse);
    });

    test('服务端关闭码翻成可读原因（令牌失效不再报「握手超时」）', () {
      expect(gatewayDownMessage(4001, 'TOKEN_INVALID'), contains('令牌已失效'));
      expect(gatewayDownMessage(4001, 'AUTH_FAILED'), contains('令牌已失效'));
      expect(gatewayDownMessage(4001, 'Device revoked'), contains('已被吊销'));
      expect(gatewayDownMessage(4001, 'AUTH_REQUIRED'), contains('没有令牌'));
      expect(gatewayDownMessage(4001, 'PAIRING_FAILED'), contains('配对码'));
      expect(gatewayDownMessage(429, null), contains('连接数已满'));
      expect(gatewayDownMessage(1006, null), contains('1006'));
      expect(gatewayDownMessage(null, null), '连接被服务端关闭');
    });

    test('没有 token 直接报错（不走网络）', () async {
      const host = DshHost(
        id: 'x',
        displayName: 'd',
        baseUrl: 'http://127.0.0.1:1',
        lastUsedAt: 1,
      );
      await expectLater(
        connectHost(host),
        throwsA(
          isA<HostConnectException>().having(
            (e) => e.message,
            'message',
            contains('token'),
          ),
        ),
      );
    });
  });

  group('IPv4 优先建连（审核端无 IPv6，2026-12-01 驳回③）', () {
    test('lookupIpv4 对 IPv4 字面量返回自身', () async {
      final a = await lookupIpv4('127.0.0.1');
      expect(a, isNotNull);
      expect(a!.address, '127.0.0.1');
      expect(a.type, InternetAddressType.IPv4);
    });

    test('buildIpv4PreferredClient 返回可用 HttpClient', () {
      final c = buildIpv4PreferredClient();
      expect(c, isA<HttpClient>());
      c.close(force: true);
    });
  });
}
