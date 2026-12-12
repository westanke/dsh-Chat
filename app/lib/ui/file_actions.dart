/// 文件打开页（md / 视频 / 音频）右上角的「分享 / 保存」动作组。
///
/// 三个页面共用：
/// - **md 文档**：字节已经在内存里（[bytes]），分享/保存直接走 `shareFile` /
///   `saveFile`，不再重新下载。
/// - **视频 / 音频**：内容在桥的 `roots/{id}/content` 端点上，只持有
///   [MediaSource]（URL + 鉴权头）。**不把整份媒体读进 Dart 内存**——几十 MB
///   的视频会直接压垮主 isolate。分享/保存都交给原生流式下载
///   （Android：系统下载器 / 缓存 + FileProvider；iOS：URLSession + 导出面板）。
///
/// 鸿蒙尚未接入这套通道（`DshPlatform.fileSaveShareSupported == false`），
/// 本控件在鸿蒙上不渲染，页面保持原样。
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../bridge/platform.dart';
import '../design/l10n.dart';
import 'media_player.dart';

class DshFileActions extends StatefulWidget {
  const DshFileActions({
    super.key,
    required this.name,
    required this.iconColor,
    this.mime,
    this.bytes,
    this.source,
  });

  /// 文件名（下载落盘与分享标题都用它）。
  final String name;

  /// 图标颜色（视频页黑底用白色，其余跟随主题）。
  final Color iconColor;

  /// MIME（md 用 `text/markdown`，媒体用块的 mediaType）。
  final String? mime;

  /// md 场景：已读进内存的字节。
  final Uint8List? bytes;

  /// 视频/音频场景：远程地址 + 鉴权头。
  final MediaSource? source;

  @override
  State<DshFileActions> createState() => _DshFileActionsState();
}

class _DshFileActionsState extends State<DshFileActions> {
  /// 分享要等原生下载完才返回（几十秒），期间禁止重复点击并给出提示。
  bool _busy = false;

  bool get _ready => widget.bytes != null || widget.source != null;

  void _tip(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _share() async {
    if (_busy || !_ready) return;
    setState(() => _busy = true);
    final isMedia = widget.source != null;
    if (isMedia) _tip(L10n.tr('ui-misc.s34'));
    try {
      final ok = isMedia
          ? await DshPlatform.shareUrl(
              name: widget.name,
              url: widget.source!.uri.toString(),
              mime: widget.mime,
              headers: widget.source!.headers,
            )
          : await DshPlatform.shareFile(
              name: widget.name,
              bytes: widget.bytes!,
              mime: widget.mime,
            );
      if (!ok) _tip(L10n.tr('ui-misc.s35'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy || !_ready) return;
    setState(() => _busy = true);
    final isMedia = widget.source != null;
    if (isMedia) _tip(L10n.tr('ui-misc.s36'));
    try {
      final ok = isMedia
          ? await DshPlatform.saveUrl(
              name: widget.name,
              url: widget.source!.uri.toString(),
              mime: widget.mime,
              headers: widget.source!.headers,
            )
          : await DshPlatform.saveFile(
              name: widget.name,
              bytes: widget.bytes!,
              mime: widget.mime,
            );
      if (ok) {
        _tip(L10n.tr('ui-misc.s37'));
      } else {
        _tip(L10n.tr('ui-misc.s38'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!DshPlatform.fileSaveShareSupported) return const SizedBox.shrink();
    if (_busy) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: widget.iconColor,
          ),
        ),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: L10n.tr('ui-misc.s39'),
          onPressed: _ready ? _share : null,
          icon: Icon(Icons.ios_share, color: widget.iconColor),
        ),
        IconButton(
          tooltip: L10n.tr('ui-misc.s40'),
          onPressed: _ready ? _save : null,
          icon: Icon(Icons.download_outlined, color: widget.iconColor),
        ),
      ],
    );
  }
}
