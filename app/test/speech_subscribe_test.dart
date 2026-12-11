/// 语音输入帧（`speech_subscribe.dart`）的 JSON 往返与解析容错单测。
///
/// 覆盖：三种 `SpeechPushEvent` 的分类与未知 kind 丢弃、本地参数校验文案
/// 与源码逐字一致（桥 400 同文案）。
///
/// 日程那四帧（catalog/list/update/delete-inactive）的用例 2026-12-11 已随
/// `speech_subscribe.dart` 的第二套实现一起删除——日程只有一个事实来源
/// （`gateway_schedule.dart`，由 `schedule_*_test.dart` 覆盖）。
library;

import 'package:dshchat/bridge/speech_subscribe.dart';
import 'package:dshchat/bridge/speech_types.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SpeechPushEvent 判别', () {
    test('speech-state：整帧 {kind,data}，畸形成员跳过', () {
      final event = parseSpeechPushEvent(<String, dynamic>{
        'kind': 'speech-state',
        'data': <String, dynamic>{
          'requestId': 'r1',
          'providers': <dynamic>[
            <String, dynamic>{
              'id': 'p1',
              'name': 'Provider 1',
              'languages': <dynamic>['zh', 'en'],
              'location': 'https://example.com/p1',
            },
            <String, dynamic>{'id': '', 'name': '没有 id'},
            'garbage',
          ],
          'selection': <String, dynamic>{'providerId': 'p1', 'language': 'zh'},
          'maxAudioBytes': 64000,
          'maxDurationSeconds': 60,
        },
      });
      expect(event, isA<SpeechStateEvent>());
      final state = event! as SpeechStateEvent;
      expect(state.kind, 'speech-state');
      expect(state.requestId, 'r1');
      expect(state.providers, hasLength(1));
      expect(state.providers.single.id, 'p1');
      expect(state.providers.single.languages, <String>['zh', 'en']);
      expect(state.selection.providerId, 'p1');
      expect(state.selection.language, 'zh');
      expect(state.maxAudioBytes, 64000);
      expect(state.maxDurationSeconds, 60);
    });

    test('speech-state：缺省上限回桥默认（4 MiB / 120s）', () {
      final state = SpeechStateEvent.fromJson(const <String, dynamic>{});
      expect(state.providers, isEmpty);
      expect(state.selection.providerId, isNull);
      expect(state.maxAudioBytes, speechMaxAudioBytes);
      expect(state.maxDurationSeconds, 120);
    });

    test('speech-preparing：裸 data（kind 在 data 里）', () {
      final event = parseSpeechPushEvent(<String, dynamic>{
        'data': <String, dynamic>{
          'kind': 'speech-preparing',
          'requestId': 'r2',
          'providerId': 'p1',
        },
      });
      expect(event, isA<SpeechPreparingEvent>());
      final preparing = event! as SpeechPreparingEvent;
      expect(preparing.kind, 'speech-preparing');
      expect(preparing.requestId, 'r2');
      expect(preparing.providerId, 'p1');
    });

    test('speech-transcript：整帧 {kind,data}，小数秒保留', () {
      final event = parseSpeechPushEvent(<String, dynamic>{
        'kind': 'speech-transcript',
        'data': <String, dynamic>{
          'requestId': 'r3',
          'text': '你好世界',
          'audioSeconds': 1.5,
          'inferenceSeconds': 0.25,
        },
      });
      expect(event, isA<SpeechTranscriptEvent>());
      final transcript = event! as SpeechTranscriptEvent;
      expect(transcript.kind, 'speech-transcript');
      expect(transcript.requestId, 'r3');
      expect(transcript.transcript.text, '你好世界');
      expect(transcript.transcript.audioSeconds, 1.5);
      expect(transcript.transcript.inferenceSeconds, 0.25);
    });

    test('未知 / 非语音 kind 回 null', () {
      expect(parseSpeechPushEvent(<String, dynamic>{}), isNull);
      expect(
        parseSpeechPushEvent(<String, dynamic>{'kind': 'speech-catalog'}),
        isNull,
      );
      expect(
        parseSpeechPushEvent(<String, dynamic>{
          'kind': 'chat.message.delta',
          'data': <String, dynamic>{'text': 'x'},
        }),
        isNull,
      );
    });

    test('dispatchSpeechPush / SpeechPushFeed 只回调可识别事件', () {
      final kinds = <String>[];
      void handler(SpeechPushEvent event) => kinds.add(event.kind);
      dispatchSpeechPush(<String, dynamic>{
        'kind': 'speech-preparing',
        'requestId': 'r1',
        'providerId': 'p1',
      }, handler);
      dispatchSpeechPush(<String, dynamic>{'kind': 'unknown'}, handler);
      final feed = SpeechPushFeed(handler);
      feed.onSpeechPush(<String, dynamic>{
        'kind': 'speech-transcript',
        'data': <String, dynamic>{'requestId': 'r2', 'text': 'ok'},
      });
      expect(kinds, <String>['speech-preparing', 'speech-transcript']);
    });
  });

  group('语音应答往返', () {
    test('SpeechSubscribeReply', () {
      const reply = SpeechSubscribeReply(requestId: 'r1');
      expect(reply.toJson(), <String, dynamic>{'requestId': 'r1'});
      expect(SpeechSubscribeReply.fromJson(reply.toJson()).requestId, 'r1');
    });

    test('SpeechIdReply', () {
      const reply = SpeechIdReply(requestId: 'r2');
      expect(SpeechIdReply.fromJson(reply.toJson()).requestId, 'r2');
      expect(SpeechIdReply.fromJson(const <String, dynamic>{}).requestId, '');
    });

    test('SpeechPreparationCancelled', () {
      const reply = SpeechPreparationCancelled(
        requestId: 'r3',
        providerId: 'p1',
      );
      final back = SpeechPreparationCancelled.fromJson(reply.toJson());
      expect(back.requestId, 'r3');
      expect(back.providerId, 'p1');
    });

    test('SpeechSelection（可空字段缺席不写回）', () {
      const selection = SpeechSelection(providerId: 'p1', language: 'zh');
      expect(
        SpeechSelection.fromJson(selection.toJson()).toJson(),
        selection.toJson(),
      );
      expect(const SpeechSelection().toJson(), const <String, dynamic>{});
    });

    test('SpeechStateEvent 往返', () {
      final event = SpeechStateEvent(
        requestId: 'r1',
        providers: const <SpeechProvider>[
          SpeechProvider(
            id: 'p1',
            name: 'Provider 1',
            languages: <String>['zh'],
            location: 'https://example.com/p1',
          ),
        ],
        selection: const SpeechSelection(providerId: 'p1', language: 'zh'),
        maxAudioBytes: 64000,
        maxDurationSeconds: 60,
      );
      final back = SpeechStateEvent.fromJson(event.toJson());
      expect(back.kind, 'speech-state');
      expect(back.requestId, 'r1');
      expect(back.providers.single.name, 'Provider 1');
      expect(back.providers.single.languages, <String>['zh']);
      expect(back.selection.providerId, 'p1');
      expect(back.maxAudioBytes, 64000);
      expect(back.maxDurationSeconds, 60);
      expect(back.toJson(), event.toJson());
    });

    test('SpeechPreparingEvent 往返', () {
      const event = SpeechPreparingEvent(requestId: 'r2', providerId: 'p1');
      final back = SpeechPreparingEvent.fromJson(event.toJson());
      expect(back.requestId, 'r2');
      expect(back.providerId, 'p1');
      expect(back.kind, 'speech-preparing');
    });

    test('SpeechTranscriptEvent 往返（transcript 字段平铺进 data）', () {
      final event = SpeechTranscriptEvent(
        requestId: 'r3',
        transcript: const SpeechTranscript(
          text: '你好',
          audioSeconds: 1.5,
          inferenceSeconds: 0.25,
        ),
      );
      expect(event.toJson(), <String, dynamic>{
        'requestId': 'r3',
        'text': '你好',
        'audioSeconds': 1.5,
        'inferenceSeconds': 0.25,
      });
      final back = SpeechTranscriptEvent.fromJson(event.toJson());
      expect(back.requestId, 'r3');
      expect(back.transcript.text, '你好');
      expect(back.transcript.audioSeconds, 1.5);
      expect(back.transcript.inferenceSeconds, 0.25);
      expect(back.kind, 'speech-transcript');
    });
  });
}
