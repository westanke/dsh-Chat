/// 助手消息里的视频块：点一下才初始化播放器（一屏多条视频不会同时起解码器）。
///
/// 播放地址与控制器的启动顺序收在 `media_player.dart`：
/// [openMediaController] 纹理优先、Android 纹理失败才换 platformView。
library;

import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../bridge/dlog.dart';
import '../bridge/gateway.dart';
import '../bridge/media.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'media_fullscreen.dart';
import 'media_player.dart';

/// 视频块：懒初始化，点按播放/暂停，失败时降级成「点按全屏」。
class DsVideoTile extends StatefulWidget {
  const DsVideoTile({
    super.key,
    required this.block,
    required this.colors,
    required this.resolver,
  });

  final ContentMediaRef block;
  final DsColors colors;
  final MediaSourceResolver resolver;

  @override
  State<DsVideoTile> createState() => _DsVideoTileState();
}

class _DsVideoTileState extends State<DsVideoTile> {
  VideoPlayerController? _controller;
  String? _error;
  bool _loading = false;

  /// 内嵌两条解码路径都失败：内嵌不可用，但全屏（另外的 Surface）可能可以。
  bool _decodeBlocked = false;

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
    // 播放器是原生解码器：错误只在「视频打不开」上屏，日志把地址（不含 token）
    // 与原生异常记进 dsh.log，诊断页可整份分享。
    Uri? uri;
    try {
      final source = await widget.resolver(widget.block);
      uri = source.uri;
      final ready = await openMediaController(source, label: widget.block.name);
      if (!mounted) {
        await ready.dispose();
        return;
      }
      ready.addListener(_onTick);
      setState(() {
        _controller = ready;
        _loading = false;
      });
      await ready.play();
    } on RequestException catch (e) {
      DshLog.w(
        'video refused: ${widget.block.name} ${e.code} ${e.message} uri=$uri',
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      DshLog.w(
        'video open failed: ${widget.block.name} '
        '${describeMediaError(e)} uri=$uri',
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        // 纹理与 platformView 都解不开（多见于 HarmonyOS 兼容层的 HiSilicon
        // 解码器）：内嵌放弃，改提示全屏播放。
        _decodeBlocked = Platform.isAndroid;
        _error = L10n.tr('chatrender.s5');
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
    if (controller == null || !controller.value.isInitialized) {
      return _placeholder();
    }
    final value = controller.value;
    final total = value.duration.inMilliseconds;
    final progress = total <= 0
        ? 0.0
        : (value.position.inMilliseconds / total).clamp(0.0, 1.0).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
          child: AspectRatio(
            aspectRatio: value.aspectRatio,
            child: GestureDetector(
              onTap: _toggle,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  VideoPlayer(controller),
                  if (!value.isPlaying)
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.play_arrow,
                        color: Colors.white,
                        size: 28,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: DsSpacing.mediaGap),
        Row(
          children: [
            InkWell(
              onTap: _toggle,
              borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
              child: Icon(
                value.isPlaying ? Icons.pause : Icons.play_arrow,
                size: 20,
                color: widget.colors.labelSecondary,
              ),
            ),
            const SizedBox(width: DsSpacing.mediaGap),
            Expanded(
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 2,
                backgroundColor: widget.colors.mdCodeBlockBg,
                color: widget.colors.labelTertiary,
              ),
            ),
            const SizedBox(width: DsSpacing.mediaGap),
            Text(
              '${mediaClock(value.position)} / ${mediaClock(value.duration)}',
              style: DsTypography.caption.copyWith(
                color: widget.colors.labelTertiary,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _openFullscreen() async {
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => FullscreenVideoPage(
          block: widget.block,
          resolver: widget.resolver,
          colors: widget.colors,
        ),
      ),
    );
    if (!mounted) return;
    if (ok == true) {
      // 返回后内嵌不必再试：标记失败态保持，「点按」仍进全屏。
      setState(() => _loading = false);
    }
  }

  Widget _placeholder() {
    final failed = _error != null;
    final blocked = _decodeBlocked;
    return InkWell(
      onTap: blocked ? _openFullscreen : _start,
      borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
      child: Container(
        width: 260,
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.codeBlockPad,
          vertical: DsSpacing.codeBlockPadV,
        ),
        decoration: BoxDecoration(
          color: widget.colors.mdCodeBlockBg,
          borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
        ),
        child: Row(
          children: [
            if (_loading)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: widget.colors.labelTertiary,
                ),
              )
            else
              Icon(
                blocked
                    ? Icons.fullscreen
                    : (failed
                          ? Icons.error_outline
                          : Icons.play_circle_outline),
                size: 20,
                color: failed
                    ? widget.colors.link
                    : widget.colors.labelTertiary,
              ),
            const SizedBox(width: DsSpacing.mediaGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.block.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.base.copyWith(
                      color: widget.colors.labelPrimary,
                    ),
                  ),
                  Text(
                    blocked
                        ? L10n.tr('chatrender.s6')
                        : (_error == null
                              ? (_loading
                                    ? L10n.tr('chatrender.s7')
                                    : L10n.tr('chatrender.s8'))
                              : L10n.tr('chatrender.s9', {'error': _error})),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.caption.copyWith(
                      color: failed
                          ? widget.colors.link
                          : widget.colors.labelTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
