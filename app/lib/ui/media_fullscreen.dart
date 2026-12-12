/// 全屏播放页（内嵌解码失败时的兜底，也适合手机小屏看长视频）。
///
/// 与内嵌 `DsVideoTile` 共用 [openMediaController] 的启动顺序：纹理优先，
/// Android 纹理失败再换 platformView。**不要在这里硬写 platformView**——
/// 纯音频/无视频轨的容器会让 `video_player_android` 的原生监听器直接抛
/// `sendInitialized called with no video playing` 并整进程退出（2026-12-09
/// 真机 mp3 闪退的事故线）。音频请走 `FullscreenAudioPage`。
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

/// 返回时 `pop(true)`，调用方据此保留「点按重新全屏」的入口。
class FullscreenVideoPage extends StatefulWidget {
  const FullscreenVideoPage({
    super.key,
    required this.block,
    required this.resolver,
    required this.colors,
  });

  final ContentMediaRef block;
  final MediaSourceResolver resolver;
  final DsColors colors;

  @override
  State<FullscreenVideoPage> createState() => _FullscreenVideoPageState();
}

class _FullscreenVideoPageState extends State<FullscreenVideoPage> {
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
        // 音频没有视频轨：platformView 兜底在原生理层会抛异常，别试。
        allowPlatformView: widget.block.isAudio ? false : null,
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
    } catch (e) {
      DshLog.w(
        'video fullscreen failed: ${widget.block.name} '
        '${describeMediaError(e)} uri=$uri',
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is RequestException ? e.message : L10n.tr('chatrender.s5');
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
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        actions: [
          DshFileActions(
            name: widget.block.name,
            mime: widget.block.mediaType,
            source: _source,
            iconColor: Colors.white,
          ),
        ],
        title: Text(
          widget.block.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: SafeArea(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (_loading)
              const CircularProgressIndicator(color: Colors.white)
            else if (!ready)
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.error_outline,
                    color: Colors.white,
                    size: 40,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _error ?? L10n.tr('chatrender.s5'),
                    style: const TextStyle(color: Colors.white70),
                  ),
                  const SizedBox(height: 16),
                  TextButton(
                    onPressed: _start,
                    child: Text(L10n.tr('chatrender.s2')),
                  ),
                ],
              )
            else ...[
              Expanded(
                child: GestureDetector(
                  onTap: _toggle,
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: controller.value.aspectRatio,
                      child: VideoPlayer(controller),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: _toggle,
                      icon: Icon(
                        controller.value.isPlaying
                            ? Icons.pause
                            : Icons.play_arrow,
                        color: Colors.white,
                      ),
                    ),
                    Expanded(
                      child: VideoProgressIndicator(
                        controller,
                        allowScrubbing: true,
                        colors: const VideoProgressColors(
                          playedColor: Colors.white,
                          bufferedColor: Colors.white24,
                          backgroundColor: Colors.white12,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '${mediaClock(controller.value.position)} / '
                      '${mediaClock(controller.value.duration)}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
