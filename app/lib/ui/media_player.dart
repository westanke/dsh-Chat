/// 媒体播放的核心：地址解析、平台闸、控制器启动。
///
/// ## 为什么不下载整段字节
///
/// 图片是「取回来再解码」，视频不一样：桥的
/// `GET /api/v1/roots/{rootId}/content` 支持 `Range`（回 206 + `Content-Range`
/// + `ETag`，边读边发），所以播放器直接拿这个 URL 边下边播。把几百 MB 读进
/// 内存再播既慢又会把手机打爆——[maxMediaFetchBytes] 只服务图片。
///
/// ## 平台口径（2026-12-09）
///
/// - Android：`video_player` 走 ExoPlayer；纹理失败时可换 platformView（见
///   [openMediaController]）。
/// - iOS：`video_player_avfoundation` 可用（钉 2.12.1，见 pubspec 注释），只有纹理。
/// - 鸿蒙：CPF `video_player_ohos`（Flutter Texture）接管；`inlineVideoSupported`
///   只在这里判一次。加平台就改这里，别在 UI 里散落判据。
///
/// ## Token 怎么过去
///
/// 播放地址就是 content 端点，鉴权和 REST 一样是 `Authorization: Bearer`。
/// `VideoPlayerController.networkUrl` 支持 `httpHeaders`，凭证跟请求头走，
/// 不进 URL（会落日志）。
///
/// 具体界面在 [DsVideoTile]（`media_video_tile.dart`）、
/// `FullscreenVideoPage`（`media_fullscreen.dart`）、
/// `FullscreenAudioPage`（`media_audio.dart`）。
library;

import 'dart:io' show Platform;

import 'package:flutter/services.dart' show PlatformException;
import 'package:video_player/video_player.dart';

import '../bridge/dlog.dart';
import '../bridge/gateway.dart';
import '../bridge/media.dart';
import '../design/l10n.dart';

/// 一次播放需要的全部材料：地址 + 请求头。
class MediaSource {
  const MediaSource({required this.uri, this.headers = const {}});

  final Uri uri;
  final Map<String, String> headers;
}

/// 由聊天页注入（拿到 gateway 才能 resolve 并带 token）。
typedef MediaSourceResolver = Future<MediaSource> Function(ContentMediaRef ref);

/// content 端点的完整地址。**纯函数**（`Uri.encodeComponent` 处理中文/空格；
/// `rootId` 是路径段，同样要编码）。
Uri mediaContentUri(String baseUrl, String rootId, String wirePath) {
  final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
  return Uri.parse(
    '$base/api/v1/roots/${Uri.encodeComponent(rootId)}/content'
    '?path=${Uri.encodeComponent(wirePath)}',
  );
}

/// 这台平台是否内嵌播放视频。**纯函数**：判据只有「平台 + 有没有解析器」。
///
/// 2026-12-09 起三端都开：鸿蒙由 CPF 维护的 `video_player_ohos`
/// （`packages/video_player/video_player_ohos`，走 Flutter Texture）接管，
/// 与 Android/iOS 同一套 `VideoPlayerController`。
bool inlineVideoSupported(String operatingSystem, {required bool hasResolver}) {
  return hasResolver &&
      (operatingSystem == 'android' ||
          operatingSystem == 'ios' ||
          operatingSystem == 'ohos');
}

/// 当前进程能不能播视频（UI 层用它决定「出播放器还是出文件行」）。
bool get inlineVideoEnabled =>
    inlineVideoSupported(Platform.operatingSystem, hasResolver: true);

/// 默认解析器：绝对路径 → 已登记根内相对路径 → content 端点 URL + Bearer 头。
MediaSourceResolver gatewayMediaSource(GatewayClient gateway) {
  return (ContentMediaRef ref) async {
    final token = gateway.token;
    if (token == null || token.isEmpty) {
      throw RequestException('NO_TOKEN', L10n.tr('chatrender.s160'));
    }
    final resolved = await gatewayResolvePath(gateway, ref.path);
    return MediaSource(
      uri: mediaContentUri(gateway.baseUrl, resolved.rootId, resolved.path),
      headers: {'Authorization': 'Bearer $token'},
    );
  };
}

/// 原生异常的可读描述（日志用，不含 token）。
String describeMediaError(Object e) =>
    e is PlatformException ? '${e.code} | ${e.message} | ${e.details}' : '$e';

/// 打开一个已解析的媒体地址，返回**已 initialize** 的控制器。
///
/// ## 顺序是「纹理优先，失败才 platformView」——不能反过来
///
/// Android 的 platformView 实现（`video_player_android` 2.13.0 的
/// `PlatformViewExoPlayerEventListener.sendInitialized`）直接从
/// `exoPlayer.videoFormat` 取宽高，`videoFormat == null` 时**在原生主线程抛
/// `IllegalStateException: sendInitialized called with no video playing`**。
/// 这个异常没有任何 Dart 侧 try/catch 接得住，进程当场退出：
/// 2026-12-09 真机（JEF-AN20）点 mp3 文件卡闪退，根因就是它。
///
/// 纯音频（mp3/m4a/wav…）和「只有音轨的 mp4 容器」都没有 videoFormat，
/// 所以绝不能走 platformView。纹理路径取的是 `exoPlayer.videoSize`
/// （`TextureExoPlayerEventListener.sendInitialized`），宽高为 0 也安全，
/// 音频能正常播。
///
/// 反过来，纹理真的初始化失败（华为兼容层实测 `setPortMode DynamicANWBuffer
/// failed`）说明容器里确实有视频轨，此时 platformView 的 `videoFormat` 必然
/// 非空，换过去才安全。iOS/鸿蒙没有 platformView 兜底（[allowPlatformView]）。
Future<VideoPlayerController> openMediaController(
  MediaSource source, {
  required String label,
  bool? allowPlatformView,
}) async {
  final fallback = allowPlatformView ?? Platform.isAndroid;
  Object? firstError;
  for (final type in <VideoViewType>[
    VideoViewType.textureView,
    if (fallback) VideoViewType.platformView,
  ]) {
    final controller = VideoPlayerController.networkUrl(
      source.uri,
      httpHeaders: source.headers,
      viewType: type,
    );
    try {
      await controller.initialize();
      return controller;
    } catch (e) {
      firstError = e;
      DshLog.w('media init failed ($type): $label ${describeMediaError(e)}');
      await controller.dispose();
    }
  }
  throw firstError ?? StateError('media init failed: $label');
}

/// `m:ss` / `h:mm:ss`。播放器不显示毫秒，够用即可。
String mediaClock(Duration value) {
  final total = value.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final mm = minutes.toString().padLeft(hours > 0 ? 2 : 1, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}
