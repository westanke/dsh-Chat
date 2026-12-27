import 'package:dshchat/bridge/git_frames.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final List<({String type, Map<String, dynamic> payload})> requests = [];
  Map<String, dynamic> reply = const <String, dynamic>{};

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    requests.add((type: type, payload: Map<String, dynamic>.from(payload)));
    return reply;
  }

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) => request(type, payload);
}

void main() {
  test('gitRead sends only whitelisted verbs with workspaceId', () async {
    final gw = _FakeGateway();
    gw.reply = <String, dynamic>{
      'name': 'repo',
      'branch': 'main',
      'dirtyCount': 2,
      'conflictedCount': 0,
    };
    final reply = await gw.gitRead('git-repo', workspaceId: 'w1', repo: '/tmp/repo');
    expect(GitRepoInfo.fromJson(reply).dirtyCount, 2);
    expect(gw.requests.single.type, 'git-repo');
    expect(gw.requests.single.payload['workspaceId'], 'w1');
    expect(() => gw.gitRead('git-status --help', workspaceId: 'w1'), throwsArgumentError);
  });

  test('gitStage refuses empty paths without all', () async {
    final gw = _FakeGateway();
    expect(() => gw.gitStage('git-stage', workspaceId: 'w1'), throwsArgumentError);
    await gw.gitStage('git-stage', workspaceId: 'w1', paths: const ['a.txt']);
    expect(gw.requests.single.payload['paths'], ['a.txt']);
  });

  test('gitPr refuses arbitrary verbs and merge sends closed method', () async {
    final gw = _FakeGateway();
    expect(() => gw.gitPr('git-push --force', workspaceId: 'w1'), throwsArgumentError);
    await gw.gitPr('git-pr-merge', workspaceId: 'w1', pr: 12, method: 'squash');
    expect(gw.requests.single.payload['method'], 'squash');
    expect(gw.requests.single.payload.containsKey('url'), isFalse);
  });

  test('models parse fromJson with explicit fields', () {
    final change = GitFileChange.fromJson(const <String, dynamic>{
      'path': 'a.txt',
      'additions': 3,
      'deletions': 1,
      'staged': true,
    });
    expect(change.additions, 3);
    expect(change.staged, isTrue);
    final commit = GitCommitInfo.fromJson(const <String, dynamic>{
      'hash': 'abc1234',
      'shortHash': 'abc1234',
      'subject': 'init',
      'files': [<String, dynamic>{'path': 'a.txt'}],
    });
    expect(commit.files.single.path, 'a.txt');
  });
}
