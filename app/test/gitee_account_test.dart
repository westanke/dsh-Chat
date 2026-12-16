import 'package:dshchat/bridge/gitee_account.dart';
import 'package:dshchat/bridge/rendezvous.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('GiteeTokens JSON 往返', () {
    final tokens = GiteeTokens(
      accessToken: 'a',
      refreshToken: 'r',
      expiresAt: 123,
      login: 'westanke',
    );
    final parsed = GiteeTokens.tryParse(_encode(tokens));
    expect(parsed?.accessToken, 'a');
    expect(parsed?.refreshToken, 'r');
    expect(parsed?.expiresAt, 123);
    expect(parsed?.login, 'westanke');
  });

  test('坏 JSON / 空令牌返回 null', () {
    expect(GiteeTokens.tryParse('not json'), isNull);
    expect(GiteeTokens.tryParse('"x"'), isNull);
    expect(
      GiteeTokens.tryParse('{"access":"","refresh":""}'),
      isNull,
    );
  });

  test('回调地址与桥端一致', () {
    expect(
      giteeRedirectUri,
      'http://127.0.0.1:3090/manage/rendezvous/oauth/callback',
    );
  });

  test('令牌平台持久化：新数据记住平台，老数据缺省 gitee', () {
    final tokens = GiteeTokens(
      accessToken: 'a',
      refreshToken: 'r',
      expiresAt: 123,
      login: 'westanke',
      platform: RendezvousPlatform.github,
    );
    expect(GiteeTokens.tryParse(_encode(tokens))?.platform,
        RendezvousPlatform.github);
    expect(
      GiteeTokens.tryParse('{"access":"a","refresh":"","login":"o"}')?.platform,
      RendezvousPlatform.gitee,
    );
  });
}

String _encode(GiteeTokens tokens) {
  final map = tokens.toJson();
  final pairs = map.entries
      .map((e) => '"${e.key}":${e.value is String ? '"${e.value}"' : e.value}')
      .join(',');
  return '{$pairs}';
}
