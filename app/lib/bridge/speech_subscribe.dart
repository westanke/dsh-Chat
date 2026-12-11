/// 语音订阅的 WS 帧客户端封装（纯协议层，不碰 UI）。
///
/// 帧族与事实来源：`speech-input-v1` —— `speech-subscribe` /
/// `speech-unsubscribe` / `speech-configure` / `speech-cancel-preparation`
/// （bridge `src/host/ws-speech.ts:222-332`）。
///
/// 职责边界：`speech.dart` 的 `SpeechClient` 管语音目录/准备/转写，本文件只补
/// **订阅生命周期**与推送判别。
///
/// 2026-12-11：这里原本还混着 `schedule-catalog` / `schedule-list` /
/// `schedule-update` / `schedule-delete-inactive` 四帧的**第二套实现**，与
/// `gateway_schedule.dart` 重复，且生产代码从未调用（只有测试在调）。已删除：
/// 日程只有一个事实来源，改协议时不用再改两处。
library;

import 'gateway.dart';
import 'speech_types.dart';

String _str(Object? v) => v is String ? v : '';
String? _strOrNull(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _intOf(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
Map<String, dynamic>? _mapOf(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : null;
List<dynamic> _listOf(Object? v) => v is List ? v : const [];
Iterable<Map<String, dynamic>> _maps(Object? v) sync* {
  for (final entry in _listOf(v)) {
    final map = _mapOf(entry);
    if (map != null) yield map;
  }
}

// ───────────────────────── 语音订阅 ─────────────────────────

/// `speech-subscribe` 应答（`ws-speech.ts:234-240`）。
class SpeechSubscribeReply {
  const SpeechSubscribeReply({required this.requestId});
  factory SpeechSubscribeReply.fromJson(Map<String, dynamic> json) =>
      SpeechSubscribeReply(requestId: _str(json['requestId']));
  final String requestId;
  Map<String, dynamic> toJson() => <String, dynamic>{'requestId': requestId};
}

/// `speech-unsubscribed` / `speech-configured` 共用的纯 id 应答
/// （`ws-speech.ts:222-225`、`:307-314`）。
class SpeechIdReply {
  const SpeechIdReply({required this.requestId});
  factory SpeechIdReply.fromJson(Map<String, dynamic> json) =>
      SpeechIdReply(requestId: _str(json['requestId']));
  final String requestId;
  Map<String, dynamic> toJson() => <String, dynamic>{'requestId': requestId};
}

/// `speech-preparation-cancelled` 应答（`ws-speech.ts:329-332`）。
class SpeechPreparationCancelled {
  const SpeechPreparationCancelled({required this.requestId,
      required this.providerId});
  factory SpeechPreparationCancelled.fromJson(Map<String, dynamic> json) =>
      SpeechPreparationCancelled(
        requestId: _str(json['requestId']),
        providerId: _str(json['providerId']),
      );
  final String requestId;
  final String providerId;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'requestId': requestId, 'providerId': providerId,
  };
}

/// `speech-state.data.selection`（`ws-speech.ts:345-368`）。
class SpeechSelection {
  const SpeechSelection({this.providerId, this.language});
  factory SpeechSelection.fromJson(Map<String, dynamic> json) =>
      SpeechSelection(providerId: _strOrNull(json['providerId']),
          language: _strOrNull(json['language']));
  final String? providerId;
  final String? language;
  Map<String, dynamic> toJson() => <String, dynamic>{
    if (providerId != null) 'providerId': providerId,
    if (language != null) 'language': language,
  };
}

/// 语音推送基类。三类推送经 [parseSpeechPushEvent] 判别。
sealed class SpeechPushEvent {
  const SpeechPushEvent();
  String get kind;
}

/// `speech-state` 推送（`ws-speech.ts:345-368`）。
///
/// 该 kind 在 bridge 的 `REQUEST_ID_ECHO_EXCLUDED_KINDS` 里
/// （`ws-protocol.ts:1043-1065`）：处理器自己写 requestId，值等于**订阅请求**的
/// requestId（`follow.requestId`），不是这条推送的 id。
final class SpeechStateEvent extends SpeechPushEvent {
  const SpeechStateEvent({required this.requestId,
      this.providers = const <SpeechProvider>[],
      this.selection = const SpeechSelection(),
      this.maxAudioBytes = speechMaxAudioBytes,
      this.maxDurationSeconds = 120});
  factory SpeechStateEvent.fromJson(Map<String, dynamic> json) {
    final providers = <SpeechProvider>[];
    for (final map in _maps(json['providers'])) {
      final provider = SpeechProvider.fromJson(map);
      if (provider.id.isNotEmpty) providers.add(provider);
    }
    return SpeechStateEvent(
      requestId: _str(json['requestId']), providers: providers,
      selection: SpeechSelection.fromJson(
          _mapOf(json['selection']) ?? const <String, dynamic>{}),
      maxAudioBytes: _intOf(json['maxAudioBytes']) ?? speechMaxAudioBytes,
      maxDurationSeconds: _intOf(json['maxDurationSeconds']) ?? 120,
    );
  }
  final String requestId;
  final List<SpeechProvider> providers;
  final SpeechSelection selection;
  final int maxAudioBytes;
  final int maxDurationSeconds;
  @override
  String get kind => 'speech-state';
  Map<String, dynamic> toJson() => <String, dynamic>{
    'requestId': requestId,
    'providers': <Map<String, dynamic>>[for (final p in providers) p.toJson()],
    'selection': selection.toJson(), 'maxAudioBytes': maxAudioBytes,
    'maxDurationSeconds': maxDurationSeconds,
  };
}

/// `speech-preparing` 推送（`ws-speech.ts:321-326`）；不在订阅回显名单里，
/// requestId 由处理器自己生成。
final class SpeechPreparingEvent extends SpeechPushEvent {
  const SpeechPreparingEvent({required this.requestId, required this.providerId});
  factory SpeechPreparingEvent.fromJson(Map<String, dynamic> json) =>
      SpeechPreparingEvent(requestId: _str(json['requestId']),
          providerId: _str(json['providerId']));
  final String requestId;
  final String providerId;
  @override
  String get kind => 'speech-preparing';
  Map<String, dynamic> toJson() => <String, dynamic>{
    'requestId': requestId, 'providerId': providerId,
  };
}

/// `speech-transcript` 推送（`ws-speech.ts:286-303`）；同样不在回显名单里。
final class SpeechTranscriptEvent extends SpeechPushEvent {
  const SpeechTranscriptEvent({required this.requestId, required this.transcript});
  factory SpeechTranscriptEvent.fromJson(Map<String, dynamic> json) =>
      SpeechTranscriptEvent(
        requestId: _str(json['requestId']),
        transcript: SpeechTranscript.fromJson(json),
      );
  final String requestId;
  final SpeechTranscript transcript;
  @override
  String get kind => 'speech-transcript';
  Map<String, dynamic> toJson() => <String, dynamic>{
    'requestId': requestId, ...transcript.toJson(),
  };
}

/// 判别一条语音推送；[frame] 可以是整帧 `{kind,data}` 或裸 data。
/// 未知/非语音 kind 返回 null（调用方直接丢弃）。
SpeechPushEvent? parseSpeechPushEvent(Map<String, dynamic> frame) {
  final data = _mapOf(frame['data']) ?? frame;
  final kind = _strOrNull(frame['kind']) ?? _strOrNull(data['kind']);
  return switch (kind) {
    'speech-state' => SpeechStateEvent.fromJson(data),
    'speech-preparing' => SpeechPreparingEvent.fromJson(data),
    'speech-transcript' => SpeechTranscriptEvent.fromJson(data),
    _ => null,
  };
}

/// 推送入口回调。
typedef SpeechPushHandler = void Function(SpeechPushEvent event);

/// 一次性喂入点：识别就回调，识别不了静默丢弃。
void dispatchSpeechPush(Map<String, dynamic> data, SpeechPushHandler handler) {
  final event = parseSpeechPushEvent(data);
  if (event != null) handler(event);
}

/// 可复用的推送喂入口，暴露任务要求的 `void onSpeechPush(data)` 形状。
class SpeechPushFeed {
  SpeechPushFeed(this.handler);
  final SpeechPushHandler handler;
  void onSpeechPush(Map<String, dynamic> data) =>
      dispatchSpeechPush(data, handler);
}

extension GatewaySpeechFrames on GatewayClient {
  /// 订阅语音输入（`speech-subscribe`，`ws-speech.ts:234-240`）。
  ///
  /// 应答后紧跟着一条 `speech-state` 推送；用 [speechPushEvents] 或
  /// [SpeechPushFeed] 接住。重复订阅会替换旧 follow，不是叠加。
  Future<SpeechSubscribeReply> subscribeSpeech() async =>
      SpeechSubscribeReply.fromJson(
          await request('speech-subscribe', const <String, dynamic>{}));

  /// 退订语音输入（`speech-unsubscribe`，`ws-speech.ts:222-225`）。
  Future<SpeechIdReply> unsubscribeSpeech() async =>
      SpeechIdReply.fromJson(
          await request('speech-unsubscribe', const <String, dynamic>{}));

  /// 修改语音 provider / 语言（`speech-configure`，`ws-speech.ts:307-314`）。
  ///
  /// 两者至少给一个，否则桥回 `bad-request`；本地先抛同样的
  /// `RequestException('BAD_REQUEST', 'Provide providerId or language')`。
  Future<SpeechIdReply> configureSpeech({String? providerId, String? language}) {
    final id = providerId?.trim() ?? '';
    final lang = language?.trim() ?? '';
    if (id.isEmpty && lang.isEmpty) {
      throw RequestException('BAD_REQUEST', 'Provide providerId or language');
    }
    return _configureSpeechRequest(id, lang);
  }

  Future<SpeechIdReply> _configureSpeechRequest(String providerId,
          String language) async =>
      SpeechIdReply.fromJson(await request('speech-configure',
          <String, dynamic>{
            if (providerId.isNotEmpty) 'providerId': providerId,
            if (language.isNotEmpty) 'language': language,
          }));

  /// 取消某 provider 的准备任务（`speech-cancel-preparation`，
  /// `ws-speech.ts:329-332`）。
  Future<SpeechPreparationCancelled> cancelSpeechPreparation(
          String providerId) async =>
      SpeechPreparationCancelled.fromJson(await request(
          'speech-cancel-preparation',
          <String, dynamic>{'providerId': providerId}));

  /// 把 gateway 的语音推送流映射成类型化事件，未知 kind 直接过滤。
  Stream<SpeechPushEvent> speechPushEvents() => speechPushes
      .map(parseSpeechPushEvent)
      .where((event) => event != null)
      .cast<SpeechPushEvent>();
}
