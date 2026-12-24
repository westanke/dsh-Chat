/// 助手回复里的媒体块渲染（`media-blocks` 投影，2026-12-08 起支持）。
///
/// 本仓 checkout 的桥当前只投影 `type:'image'`（attach 引用），媒体块
/// （`type:'media'`，含视频）要等桥侧投影上线；客户端这块是**就绪态**：
/// 块出现即渲染，不出现不影响任何现有消息。
///
/// 三类块各走一条路：
/// - **图片**：resolve → content 取字节 → 内存解码（单张上限
///   [maxMediaFetchBytes]，超了不下载，显示「图片过大」）；
/// - **视频**：不出字节，交给 [DsVideoTile] 用 Range 流式播放
///   （平台闸在 [inlineVideoEnabled]）；
/// - **音频**：文件行 → `openWorkspaceFile` → `FullscreenAudioPage`（只用纹理
///   路径；千万别把它塞进全屏视频页，platformView 对纯音频会原生死锁整进程）；
/// - **其余（普通文件）**：只显示文件行，不假装能打开。
///
/// 无内嵌解码器的平台（桌面）视频/音频仍然点按交给系统（`openWorkspaceFile`）。
///
/// 图片结果做进程内缓存：编辑器类对话经常把同一张图引用多次（前后几轮都说
/// 同一张），重复下载既慢又费流量。缓存键是 `path`，图片走**不可变**语义
/// （`loadImmutable`，弱 ETag = size+mtime，桥侧 `etagFromStat` 同口径）。
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../design/l10n.dart';
import '../bridge/asset_cache.dart';
import '../bridge/dlog.dart';
import '../bridge/gateway.dart';
import '../bridge/media.dart';
import '../design/tokens.dart';
import 'file_open.dart';
import 'media_player.dart';
import 'media_video_tile.dart';

/// 单张图片取字节的上限（与 fork 同值 24 MiB）。超过就不下载。
const int maxMediaFetchBytes = 24 * 1024 * 1024;

/// 「交给系统播放器」的字节上限。
///
/// 鸿蒙没有 `video_player` 实现（[inlineVideoEnabled] 为 false），视频/音频
/// 只能落成文件行再交给系统：`DshPlatform.openFile` 的契约是**整份字节**，
/// 原生写进 cacheDir 后 `startAbility(viewData)`。这条路本质是「读进内存」，
/// 所以给一个上限：超过就明确提示，不硬啃。
const int maxSystemMediaOpenBytes = 64 * 1024 * 1024;

/// 一块媒体需要的最小材料（聊天页注入）。图片取字节与视频取地址是两个入口，
/// 都收在同一个类里，方便按消息/块缓存。
class MediaFetcher {
  MediaFetcher({required this.gateway, AssetCache? cache})
    : _cache = cache; // ignore: prefer_initializing_formals

  final GatewayClient gateway;
  final AssetCache? _cache;

  /// 取一张图片的字节。缓存键是绝对路径——媒体块指向工作区**可变**文件
  /// （编辑器截图会原地更新），所以不能走 `loadImmutable` 的「永不改」口径；
  /// 这里按路径落盘、命中即用，文件被重写后路径不变、内容可能更新，
  /// 失败只在「这次会话里」缓存，不跨会话固定旧图。
  Future<Uint8List> imageBytes(ContentMediaRef block) {
    if (block.path.isEmpty) {
      throw RequestException('BAD_PATH', L10n.tr('chatui.s69'));
    }
    final cache = _cache;
    if (cache == null) return _fetch(block.path);
    // 进程内记忆：同一条消息里同一路径出现两次只取一次（弱校验不做——
    // 桥侧 mtime 精度只到秒，刚生成的截图可能同秒重写，宁可按会话重拉）。
    final memo = _memo[block.path];
    if (memo != null) return memo;
    final future = _fetch(block.path);
    _memo[block.path] = future;
    return future;
  }

  final Map<String, Future<Uint8List>> _memo = {};

  Future<Uint8List> _fetch(String path) async {
    final resolved = await gatewayResolvePath(gateway, path);
    final size = resolved.size;
    if (size != null && size > maxMediaFetchBytes) {
      throw RequestException('FILE_TOO_LARGE', L10n.tr('chatui.s70'));
    }
    final bytes = await gatewayReadFileBytes(
      gateway,
      resolved.rootId,
      resolved.path,
    );
    if (bytes.length > maxMediaFetchBytes) {
      throw RequestException('FILE_TOO_LARGE', L10n.tr('chatui.s70'));
    }
    return Uint8List.fromList(bytes);
  }
}

/// 一条消息的媒体块列表。顺序与 content 数组一致。
class DsMediaList extends StatelessWidget {
  const DsMediaList({
    super.key,
    required this.blocks,
    required this.fetcher,
    required this.colors,
  });

  final List<ContentMediaRef> blocks;
  final MediaFetcher fetcher;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    if (blocks.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < blocks.length; i++) ...[
          if (i > 0) const SizedBox(height: DsSpacing.mediaGap),
          _MediaBlock(block: blocks[i], fetcher: fetcher, colors: colors),
        ],
      ],
    );
  }
}

class _MediaBlock extends StatelessWidget {
  const _MediaBlock({
    required this.block,
    required this.fetcher,
    required this.colors,
  });

  final ContentMediaRef block;
  final MediaFetcher fetcher;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    if (block.isImage) {
      return _MediaImage(block: block, fetcher: fetcher, colors: colors);
    }
    if (block.isVideo && inlineVideoEnabled) {
      return DsVideoTile(
        block: block,
        colors: colors,
        resolver: gatewayMediaSource(fetcher.gateway),
      );
    }
    // 音频一律走文件行（点按 → `FullscreenAudioPage`）；没有内嵌解码器的
    // 平台（桌面）的视频也走这里，交给系统播放器。
    if (block.isVideo || block.isAudio) {
      return _MediaFileTile(
        block: block,
        colors: colors,
        note: inlineVideoEnabled
            ? L10n.tr('chatui.s71', {'kind': block.kindLabel})
            : L10n.tr('chatui.s72', {'kind': block.kindLabel}),
        onTap: () => openWorkspaceFile(
          context,
          gateway: fetcher.gateway,
          path: block.path,
          name: block.name,
          colors: colors,
          maxBytes: maxSystemMediaOpenBytes,
        ),
      );
    }
    return _MediaFileTile(block: block, colors: colors);
  }
}

/// 图片块：先出骨架，20 个点的细方块；点开看大图。
class _MediaImage extends StatefulWidget {
  const _MediaImage({
    required this.block,
    required this.fetcher,
    required this.colors,
  });

  final ContentMediaRef block;
  final MediaFetcher fetcher;
  final DsColors colors;

  @override
  State<_MediaImage> createState() => _MediaImageState();
}

class _MediaImageState extends State<_MediaImage> {
  Uint8List? _bytes;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final bytes = await widget.fetcher.imageBytes(widget.block);
      if (!mounted) return;
      setState(() {
        _bytes = bytes;
        _loading = false;
      });
    } on RequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      DshLog.w('media image failed: ${widget.block.path} $e');
      if (!mounted) return;
      setState(() {
        _error = L10n.tr('chatui.s20');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
        child: GestureDetector(
          onTap: () => _openFullScreen(context, bytes),
          child: Image.memory(
            bytes,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            errorBuilder: (context, error, stack) => _MediaFileTile(
              block: widget.block,
              colors: widget.colors,
              note: L10n.tr('chatui.s73'),
            ),
          ),
        ),
      );
    }
    return _MediaFileTile(
      block: widget.block,
      colors: widget.colors,
      note: _loading
          ? L10n.tr('chatui.s74')
          : (_error ?? L10n.tr('chatui.s20')),
      failed: !_loading && _error != null,
      loading: _loading,
      onTap: _loading ? null : _load,
    );
  }

  void _openFullScreen(BuildContext context, Uint8List bytes) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.85),
      builder: (context) => GestureDetector(
        onTap: () => Navigator.of(context).pop(),
        child: InteractiveViewer(
          maxScale: 5,
          child: Image.memory(bytes, fit: BoxFit.contain),
        ),
      ),
    );
  }
}

/// 非图片（或图片失败）的文件行：图标 + 文件名 + 状态/原因。
class _MediaFileTile extends StatelessWidget {
  const _MediaFileTile({
    required this.block,
    required this.colors,
    this.note,
    this.failed = false,
    this.loading = false,
    this.onTap,
  });

  final ContentMediaRef block;
  final DsColors colors;

  /// 取代默认的「Kind · 路径」提示（加载中/失败原因/降级说明）。
  final String? note;
  final bool failed;
  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final subtitle = note ?? L10n.tr('chatui.s75', {'kind': block.kindLabel});
    final isVideo = block.isVideo;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
      child: Container(
        width: 280,
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.codeBlockPad,
          vertical: DsSpacing.codeBlockPadV,
        ),
        decoration: BoxDecoration(
          color: colors.mdCodeBlockBg,
          borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
        ),
        child: Row(
          children: [
            if (loading)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.labelTertiary,
                ),
              )
            else
              Icon(
                failed
                    ? Icons.error_outline
                    : (isVideo
                          ? Icons.videocam_outlined
                          : (block.isAudio
                                ? Icons.graphic_eq
                                : Icons.insert_drive_file_outlined)),
                size: 20,
                color: failed ? colors.link : colors.labelTertiary,
              ),
            const SizedBox(width: DsSpacing.mediaGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    block.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.base.copyWith(
                      color: colors.labelPrimary,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.caption.copyWith(
                      color: failed ? colors.link : colors.labelTertiary,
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

/// 桥未投影媒体块时的正文降级：认出视频/音频绝对路径 → 先 resolve，
/// 解析得到的才渲染（解析不到静默不显示，正文不动）。
///
/// 与 [DsMediaList] 的区别只在「素材从哪来」：这里从正文文本里认路径，
/// 块本体仍走同一条渲染管线，桥侧投影上线后本组件自然闲置（块优先）。
class DsInlineMediaFromText extends StatefulWidget {
  const DsInlineMediaFromText({
    super.key,
    required this.text,
    required this.fetcher,
    required this.colors,
  });

  final String text;
  final MediaFetcher fetcher;
  final DsColors colors;

  @override
  State<DsInlineMediaFromText> createState() => _DsInlineMediaFromTextState();
}

class _DsInlineMediaFromTextState extends State<DsInlineMediaFromText> {
  List<ContentMediaRef> _resolved = const [];

  @override
  void initState() {
    super.initState();
    _probe();
  }

  @override
  void didUpdateWidget(DsInlineMediaFromText oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 流式内容逐帧变长：同一个文件路径只探一次，路径集合变了才重探。
    if (widget.text != oldWidget.text &&
        _pathsOf(widget.text) != _pathsOf(oldWidget.text)) {
      _probe();
    }
  }

  String? _lastProbe;
  Set<String> _pathsOf(String text) =>
      mediaRefsFromText(text).map((r) => r.path).toSet();

  Future<void> _probe() async {
    final refs = mediaRefsFromText(widget.text);
    if (refs.isEmpty) return;
    final key = refs.map((r) => r.path).join('\n');
    if (key == _lastProbe) return;
    _lastProbe = key;
    final ok = <ContentMediaRef>[];
    for (final ref in refs) {
      try {
        await gatewayResolvePath(widget.fetcher.gateway, ref.path);
        ok.add(ref);
      } on RequestException {
        // 路径不在已登记根 / 文件已删：不当媒体显示，正文照旧。
      } catch (e) {
        DshLog.w('inline media probe failed: ${ref.path} $e');
      }
    }
    if (!mounted) return;
    setState(() => _resolved = ok);
  }

  @override
  Widget build(BuildContext context) {
    if (_resolved.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: DsMediaList(
        blocks: _resolved,
        fetcher: widget.fetcher,
        colors: widget.colors,
      ),
    );
  }
}
