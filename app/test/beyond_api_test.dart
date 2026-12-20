/// 比扬云控制面解析单测：节点列表各种响应形状 + 记住账号开关。
///
/// 真机 2026-12-20「没有返回可用节点」根因回归：v2 的 ApiResult 包装
/// （data 是 Map）旧解析器直接跳过 → 空；这里逐个形状钉住。
library;

import 'dart:convert';

import 'package:dshchat/bridge/beyond/beyond_api.dart';
import 'package:dshchat/bridge/beyond_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('节点端点 v2 全量优先（带尾斜杠），v1 备选兜底', () {
    expect(
      kBeyondNodeEndpoints.first,
      '/api/v2/tunnel/smartwan/network/',
      reason: 'v1 只返回 4 个同 IP 备选节点，桥所在 VIP西南只在 v2；v2 无尾斜杠会 301',
    );
    expect(kBeyondNodeEndpoints.last, '/api/v1/tunnel/smartwan/network/nodes');
  });

  group('beyondParseNodes', () {
    test('裸 List 节点', () {
      final nodes = beyondParseNodes(jsonDecode(jsonEncode([
        {'name': '成都', 'ip': '1.2.3.4', 'port': 31820, 'cipher': 'ck'},
        {'name': '武汉', 'host': '5.6.7.8', 'tcp_port': 9000, 'key': 'cw'},
      ])));
      expect(nodes.length, 2);
      expect(nodes.first.host, '1.2.3.4');
      expect(nodes.first.port, 31820);
      expect(nodes.first.cipher, 'ck');
      expect(nodes[1].host, '5.6.7.8');
      expect(nodes[1].port, 9000);
    });

    test('ApiResult 包装：data 是 Map，内含 nodes（真机根因回归）', () {
      final nodes = beyondParseNodes(jsonDecode(jsonEncode({
        'code': 0,
        'message': 'ok',
        'data': {
          'nodes': [
            {'name': 'VIP西南', 'ip': '198.51.100.20', 'port': 31820, 'cipher': 'cv'},
          ],
        },
      })));
      expect(nodes.length, 1);
      expect(nodes.first.host, '198.51.100.20');
      expect(nodes.first.cipher, 'cv');
    });

    test('NodeListResult 的 direct 字段', () {
      final nodes = beyondParseNodes(jsonDecode(jsonEncode({
        'data': {
          'direct': [
            {'ip': '9.9.9.9', 'port': 443, 'cipher': 'cd'},
          ],
        },
      })));
      expect(nodes.length, 1);
      expect(nodes.first.host, '9.9.9.9');
    });

    test('字符串化 JSON 列表', () {
      final payload = jsonEncode([
        {'host': '4.4.4.4', 'port': 1234, 'cipher': 'cx'},
      ]);
      final nodes = beyondParseNodes({'data': payload});
      expect(nodes.length, 1);
      expect(nodes.first.host, '4.4.4.4');
    });

    test('单节点对象（v1 /nodes 响应可能直接是 ip/port/cipher）', () {
      final nodes = beyondParseNodes(jsonDecode(jsonEncode({
        'ip': '203.0.113.10',
        'port': 51820,
        'cipher': 'csingle',
      })));
      expect(nodes.length, 1);
      expect(nodes.first.host, '203.0.113.10');
      expect(nodes.first.cipher, 'csingle');
    });

    test('嵌套 data 下钻多层 + items 键', () {
      final nodes = beyondParseNodes(jsonDecode(jsonEncode({
        'result': {
          'data': {
            'items': [
              {'address': '2.2.2.2', 'port': 22, 'password': 'ci'},
            ],
          },
        },
      })));
      // result 不在下钻键表里 → 应返回空（不是无脑递归任意键，避免把配置误认节点）
      expect(nodes, isEmpty);
    });

    test('空/异形响应不抛异常', () {
      expect(beyondParseNodes(null), isEmpty);
      expect(beyondParseNodes({}), isEmpty);
      expect(beyondParseNodes({'data': {}}), isEmpty);
      expect(beyondParseNodes('not json'), isEmpty);
    });
  });

  group('TUN 配置跨端字段', () {
    test('toJson 同时发 ip 与 networkIp，round-trip 不变', () {
      const net = BeyondNetwork(
        ip: '100.64.0.2',
        mask: '255.255.255.0',
        gateway: '100.64.0.1',
        routes: ['100.64.0.0/10'],
        dns: ['119.29.29.29'],
        clusterId: 1,
        mtu: 1420,
      );
      final json = net.toJson();
      expect(json['ip'], '100.64.0.2');
      expect(json['networkIp'], '100.64.0.2',
          reason: 'Android 原生旧版只读 networkIp，双键都发避免 bad_args');
      final restored = BeyondNetwork.fromJson(json);
      expect(restored.ip, '100.64.0.2');
      expect(restored.mtu, 1420);
    });
  });

  group('记住账号密码', () {
    test('默认记住：保存后 load 能回填', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = BeyondService.instance;
      await svc.load();
      expect(svc.remember, isTrue);

      const c = BeyondSavedCredentials(
        email: 'a@b.com',
        password: 'pwd',
        baseUrl: 'https://api1.beyondnetwork.cn',
      );
      await svc.setRemember(true);
      await svc.saveCredentials(c);

      // 重新 load 模拟重启：账号应回填。
      await svc.load();
      expect(svc.saved.email, 'a@b.com');
      expect(svc.saved.password, 'pwd');
    });

    test('关闭记住：清除已存凭据，load 不再回填', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = BeyondService.instance;
      await svc.setRemember(true);
      await svc.saveCredentials(
        const BeyondSavedCredentials(email: 'x@y.com', password: 'secret'),
      );
      expect(svc.saved.email, 'x@y.com');

      await svc.setRemember(false);
      expect(svc.remember, isFalse);
      expect(svc.saved.email, isEmpty, reason: '关闭记住应立即清空内存账号');
      expect(svc.saved.password, isEmpty);

      await svc.load();
      expect(svc.remember, isFalse, reason: '记住开关本身也应持久化');
      expect(svc.saved.email, isEmpty, reason: '重启后不该回填已清除的账号');
    });

    test('关闭记住时保存只更新内存、不落盘', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = BeyondService.instance;
      await svc.setRemember(false);
      await svc.saveCredentials(
        const BeyondSavedCredentials(email: 'temp@z.com', password: 'p'),
      );
      expect(svc.saved.email, 'temp@z.com', reason: '本次会话内仍可用');

      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('dsh.beyond.credentials'), isNull,
          reason: '关闭记住时绝不写盘');
    });
  });
}
