/// 音频播放页（mp3 / m4a / wav / flac…）。
///
/// **为什么音频要单独一页，而不是复用全屏视频页**：视频页在 Android 上的
/// 兜底是 platformView，而 `video_player_android` 2.13.0 的
/// `PlatformViewExoPlayerEventListener.sendInitialized` 在
/// `exoPlayer.videoFormat == null`（纯音频必然如此）时直接抛
/// `IllegalStateException: sendInitialized called with no video playing`——
/// 这是原生主线程的未捕获异常，Dart 侧 catch 不住，进程当场退出。
/// 2026-12-09 真机上「点 mp3 文件卡自动退出」就是这个。
///
/// 音频只用纹理路径（[openMediaController] 的第一个分支）：没有视频轨时
/// 宽高为 0，安全。界面也不渲染 `VideoPlayer`，只出图标、进度与按钮。
library;

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../bridge/dlog.dart';
import '../bridge/gateway.dart';
import '../bridge/media.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'file_actions.dart';
import 'media_player.dart';

class FullscreenAudioPage extends StatefulWidget {
  const FullscreenAudioPage({
    super.key,
    required this.block,
    required this.resolver,
    required this.colors,
  });

  final ContentMediaRef block;
  final MediaSourceResolver resolver;
  final DsColors colors;

  @override
  State<FullscreenAudioPage> createState() => _FullscreenAudioPageState();
}

class _FullscreenAudioPageState extends State<FullscreenAudioPage> {
  VideoPlayerController? _controller;
  MediaSource? _source;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _controller?.removeListener(_onTick);
    _controller?.dispose();
    super.dispose();
  }

  void _onTick() {
    if (mounted) setState(() {});
  }

  Future<void> _start() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    Uri? uri;
    try {
      final source = await widget.resolver(widget.block);
      uri = source.uri;
      _source = source;
      final controller = await openMediaController(
        source,
        label: widget.block.name,
        // 音频永远不试 platformView（见文件头注释）。
        allowPlatformView: false,
      );
      if (!mounted) {
        await controller.dispose();
        return;
      }
      controller.addListener(_onTick);
      setState(() {
        _controller = controller;
        _loading = false;
      });
      await controller.play();
    } on RequestException catch (e) {
      DshLog.w(
        'audio refused: ${widget.block.name} ${e.code} ${e.message} uri=$uri',
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      DshLog.w(
        'audio open failed: ${widget.block.name} '
        '${describeMediaError(e)} uri=$uri',
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = L10n.tr('chatrender.s1');
      });
    }
  }

  Future<void> _toggle() async {
    final controller = _controller;
    if (controller == null) return;
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      if (controller.value.position >= controller.value.duration) {
        await controller.seekTo(Duration.zero);
      }
      await controller.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final ready = controller != null && controller.value.isInitialized;
    final colors = widget.colors;
    return Scaffold(
      backgroundColor: colors.bgBase,
      appBar: AppBar(
        backgroundColor: colors.bgBase,
        foregroundColor: colors.labelPrimary,
        actions: [
          DshFileActions(
            name: widget.block.name,
            mime: widget.block.mediaType,
            source: _source,
            iconColor: colors.labelPrimary,
          ),
        ],
        title: Text(
          widget.block.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DsTypography.h4.copyWith(color: colors.labelPrimary),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.codeBlockPad,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_loading)
                CircularProgressIndicator(color: colors.brand)
              else if (!ready)
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.error_outline,
                      color: colors.labelTertiary,
                      size: 40,
                    ),
                    const SizedBox(height: DsSpacing.mediaGap),
                    Text(
                      _error ?? L10n.tr('chatrender.s1'),
                      textAlign: TextAlign.center,
                      style: DsTypography.base.copyWith(color: colors.link),
                    ),
                    const SizedBox(height: DsSpacing.mediaGap),
                    TextButton(
                      onPressed: _start,
                      child: Text(L10n.tr('chatrender.s2')),
                    ),
                  ],
                )
              else ...[
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    color: colors.mdCodeBlockBg,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.graphic_eq,
                    size: 44,
                    color: colors.labelSecondary,
                  ),
                ),
                const SizedBox(height: DsSpacing.blockGap),
                Text(
                  widget.block.name,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.baseStrong.copyWith(
                    color: colors.labelPrimary,
                  ),
                ),
                const SizedBox(height: DsSpacing.mediaGap),
                Text(
                  '${L10n.tr('chatrender.s3')}'
                  '${controller.value.isPlaying ? '正在播放' : '已暂停'}',
                  style: DsTypography.caption.copyWith(
                    color: colors.labelTertiary,
                  ),
                ),
                const SizedBox(height: DsSpacing.blockGap),
                VideoProgressIndicator(
                  controller,
                  allowScrubbing: true,
                  colors: VideoProgressColors(
                    playedColor: colors.brand,
                    bufferedColor: colors.borderL3,
                    backgroundColor: colors.bgOverlay,
                  ),
                ),
                const SizedBox(height: DsSpacing.mediaGap),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      mediaClock(controller.value.position),
                      style: DsTypography.caption.copyWith(
                        color: colors.labelTertiary,
                      ),
                    ),
                    Text(
                      mediaClock(controller.value.duration),
                      style: DsTypography.caption.copyWith(
                        color: colors.labelTertiary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: DsSpacing.mediaGap),
                IconButton(
                  onPressed: _toggle,
                  iconSize: 48,
                  color: colors.brand,
                  icon: Icon(
                    controller.value.isPlaying
                        ? Icons.pause_circle_filled
                        : Icons.play_circle_filled,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
