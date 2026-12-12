// release_check 单测（2026-11-15 更新链路修复，2026-12-12 三源接入）：
// - 附件匹配两套历史命名（dsh-Chat-v*.apk / dshchat-*_N-android.apk）
// - 三源探测链：Gitee → AtomGit → GitHub（每源列表优先、latest 兜底）
// - 版本比较 isNewerVersion 边界
import 'dart:convert';

import 'package:dshchat/bridge/release_check.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json'},
    );

Map<String, Object> _release(String tag, List<Map<String, Object>> assets) =>
    {'tag_name': tag, 'body': 'notes', 'assets': assets};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('识别 sync-gitee-release.sh 命名（dshchat- 前缀）', () async {
    final client = MockClient((r) async => _json(_release('v1.0.14', [
          {
            'name': 'dshchat-1.0.14_15-android.apk',
            'browser_download_url':
                'https://gitee.com/westanke/dsh-Chat/releases/download/v1.0.14/x.apk',
            'size': 27053056,
          },
        ])));
    final rel = await fetchLatestRelease(client: client);
    expect(rel.tag, 'v1.0.14');
    expect(rel.versionParts, [1, 0, 14]);
    expect(rel.apkName, 'dshchat-1.0.14_15-android.apk');
    expect(rel.size, 27053056);
  });

  test('仍识别 release.sh 旧命名（dsh-Chat- 前缀）', () async {
    final client = MockClient((r) async => _json(_release('v1.0.13', [
          {
            'name': 'dsh-Chat-v1.0.13.apk',
            'browser_download_url': 'https://example.com/a.apk',
          },
        ])));
    expect((await fetchLatestRelease(client: client)).apkName,
        'dsh-Chat-v1.0.13.apk');
  });

  test('非 APK / 异名资产被跳过；无 APK 抛异常', () async {
    final none = MockClient((r) async =>
        _json(_release('v1.0.14', [
          {
            'name': 'dshchat-1.0.14_15-ios-unsigned.ipa',
            'browser_download_url': 'https://example.com/a.ipa',
          },
        ])));
    expect(() => fetchLatestRelease(client: none), throwsException);
  });

  test('Gitee 挂了依次回退 AtomGit、GitHub', () async {
    final client = MockClient((r) async {
      if (r.url.host.endsWith('gitee.com')) {
        return http.Response('gateway timeout', 504);
      }
      if (r.url.host.endsWith('atomgit.com')) {
        return http.Response('boom', 502);
      }
      return _json(_release('v1.0.15', [
        {
          'name': 'dshchat-1.0.15_16-android.apk',
          'browser_download_url': 'https://github.com/x.apk',
        },
      ]));
    });
    final rel = await fetchLatestRelease(client: client);
    expect(rel.tag, 'v1.0.15');
    expect(rel.versionParts, [1, 0, 15]);
  });

  test('Gitee 挂了由 AtomGit 接住（三源第二站）', () async {
    final client = MockClient((r) async {
      if (r.url.host.endsWith('gitee.com')) {
        return http.Response('gateway timeout', 504);
      }
      // AtomGit 的资产字段与 Gitee 同形。
      return _json(_release('v1.0.61', [
        {
          'name': 'dsh-Chat-v1.0.61.apk',
          'browser_download_url':
              'https://atomgit.com/westanke163/dsh-Chat/releases/download/v1.0.61/dsh-Chat-v1.0.61.apk',
        },
      ]));
    });
    final rel = await fetchLatestRelease(client: client);
    expect(rel.tag, 'v1.0.61');
    expect(rel.apkUrl, contains('atomgit.com'));
  });

  test('列表接口用 per_page=100，不截断最新批次（2026-12-12 修复）', () async {
    String? seenQuery;
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/releases')) {
        seenQuery = r.url.query;
        return _json(_release('v1.0.60', [
          {
            'name': 'dsh-Chat-v1.0.60.apk',
            'browser_download_url': 'https://example.com/60.apk',
          },
        ]));
      }
      return http.Response('err', 500);
    });
    await fetchLatestRelease(client: client);
    expect(seenQuery, contains('per_page=100'));
  });

  test('三站都失败抛异常', () async {
    final client = MockClient((r) async => http.Response('err', 503));
    expect(() => fetchLatestRelease(client: client), throwsException);
  });

  test('列表里挑版本号最高的，不被「最后创建」的旧版本骗到（2026-12-04 事故）',
      () async {
    // Gitee 列表按创建时间倒序：重建过的 v1.0.28 排在最前且没有 APK；
    // v1.0.48 排在后面但带 APK —— 必须挑出 v1.0.48。
    final client = MockClient((r) async {
      if (r.url.host.endsWith('gitee.com') && r.url.path.endsWith('/releases')) {
        return _json([
          _release('v1.0.28', []),
          _release('v1.0.46', [
            {
              'name': 'dsh-Chat-v1.0.46.apk',
              'browser_download_url': 'https://example.com/46.apk',
            },
          ]),
          _release('v1.0.48', [
            {
              'name': 'dsh-Chat-v1.0.48.apk',
              'browser_download_url': 'https://example.com/48.apk',
            },
          ]),
        ]);
      }
      return http.Response('err', 503);
    });
    final rel = await fetchLatestRelease(client: client);
    expect(rel.tag, 'v1.0.48');
    expect(rel.apkUrl, 'https://example.com/48.apk');
  });

  test('列表接口挂了仍能退回 latest 接口', () async {
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/releases')) {
        return http.Response('boom', 500);
      }
      return _json(_release('v1.0.47', [
        {
          'name': 'dsh-Chat-v1.0.47.apk',
          'browser_download_url': 'https://example.com/47.apk',
        },
      ]));
    });
    expect((await fetchLatestRelease(client: client)).tag, 'v1.0.47');
  });

  test('isNewerVersion 逐位比较：相等/更高/更低/补零', () {
    expect(isNewerVersion([1, 0, 14], [1, 0, 14]), isFalse);
    expect(isNewerVersion([1, 0, 15], [1, 0, 14]), isTrue);
    expect(isNewerVersion([1, 0, 14], [1, 0, 15]), isFalse);
    expect(isNewerVersion([1, 1, 0], [1, 0, 99]), isTrue);
    expect(isNewerVersion([2, 0, 0], [1, 9, 9]), isTrue);
  });
}
