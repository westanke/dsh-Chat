/// 本轮生成文件卡：「生成了 N 个文件」+ 缩略图 + 文件名 + 类型说明。
///
/// 对照 dsh-go（app/lib/ui/chat/widgets/artifact_card.dart）：最多列 4 行，
/// 超出的收进「全部 N 个文件」。缩略图只在图片且能取到字节时显示，取不到
/// 退回类型图标——不留一个永远空着的方块。
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design/l10n.dart';
import '../bridge/capabilities.dart';
import '../bridge/capability_gate.dart';
import '../bridge/gateway.dart';
import '../design/tokens.dart';
import 'file_open.dart';
import 'file_ops_sheet.dart';
import 'turn_changes.dart';

class ArtifactCard extends StatefulWidget {
  const ArtifactCard({
    super.key,
    required this.files,
    required this.colors,
    this.gateway,
    this.rootId,
  });

  final List<ArtifactFile> files;
  final DsColors colors;
  final GatewayClient? gateway;

  /// 当前会话工作区的已登记根；拿不到就 null（桥落首个已登记根）。
  final String? rootId;

  @override
  State<ArtifactCard> createState() => _ArtifactCardState();
}

class _ArtifactCardState extends State<ArtifactCard> {
  static const int _shownCount = 4;

  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    final files = widget.files;
    final visible = _expanded ? files : files.take(_shownCount).toList();
    final hidden = files.length - visible.length;
    return Container(
      decoration: BoxDecoration(
        color: colors.bgLayer1,
        borderRadius: BorderRadius.circular(DsSpacing.bubbleRadius),
        border: Border.all(color: colors.borderL2),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                Icon(
                  Icons.auto_awesome,
                  size: 17,
                  color: colors.labelSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    L10n.tr('chatui.s107', {'count': files.length}),
                    style: DsTypography.smallStrong.copyWith(
                      color: colors.labelPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          for (final file in visible)
            _ArtifactRow(
              file: file,
              colors: colors,
              gateway: widget.gateway,
              rootId: widget.rootId,
            ),
          if (hidden > 0)
            InkWell(
              onTap: () => setState(() => _expanded = true),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Row(
                  children: [
                    Text(
                      L10n.tr('chatui.s108', {'count': files.length}),
                      style: DsTypography.small.copyWith(color: colors.brand),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.keyboard_arrow_down,
                      size: 18,
                      color: colors.brand,
                    ),
                  ],
                ),
              ),
            )
          else
            const SizedBox(height: 6),
        ],
      ),
    );
  }
}

class _ArtifactRow extends StatelessWidget {
  const _ArtifactRow({
    required this.file,
    required this.colors,
    required this.gateway,
    required this.rootId,
  });

  final ArtifactFile file;
  final DsColors colors;
  final GatewayClient? gateway;
  final String? rootId;

  void _open(BuildContext context) {
    final client = gateway;
    if (client == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(L10n.tr('chatui.s109'))));
      return;
    }
    openWorkspaceFile(
      context,
      gateway: client,
      path: file.path,
      name: file.name,
      colors: colors,
    );
  }

  void _share(BuildContext context) {
    final client = gateway;
    if (client == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(L10n.tr('chatui.s110'))));
      return;
    }
    shareWorkspaceFile(
      context,
      gateway: client,
      path: file.path,
      name: file.name,
    );
  }

  bool _canFileOps(GatewayClient client) =>
      CapabilityGate.enabled(client, DsCapabilities.fileBrowse) ||
      CapabilityGate.enabled(client, DsCapabilities.fileWrite) ||
      CapabilityGate.enabled(client, DsCapabilities.fileTrash) ||
      CapabilityGate.enabled(client, DsCapabilities.attachmentChunkedUpload);

  Future<void> _showMenu(BuildContext context) async {
    final client = gateway;
    if (client == null) return;
    await showFileOpsSheet(
      context,
      gateway: client,
      colors: colors,
      path: file.path,
      name: file.name,
      rootId: rootId,
      onOpen: () => _open(context),
      onShare: () => _share(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final client = gateway;
    return InkWell(
      onTap: () => _open(context),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
        child: Row(
          children: [
            _Thumb(file: file, colors: colors, gateway: gateway),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.small.copyWith(
                      color: colors.labelPrimary,
                    ),
                  ),
                  Text(
                    file.caption,
                    style: DsTypography.codeBlockLabel.copyWith(
                      color: colors.labelTertiary,
                    ),
                  ),
                ],
              ),
            ),
            if (client != null && _canFileOps(client))
              InkWell(
                onTap: () => _showMenu(context),
                borderRadius: BorderRadius.circular(DsSpacing.inlineCodeRadius),
                child: Padding(
                  padding: const EdgeInsets.all(DsSpacing.liGap),
                  child: Icon(
                    Icons.more_horiz,
                    size: DsSpacing.actionIconSize,
                    color: colors.labelTertiary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 40×40 缩略图：图片走网关取字节，其余用类型图标。
class _Thumb extends StatelessWidget {
  const _Thumb({
    required this.file,
    required this.colors,
    required this.gateway,
  });

  final ArtifactFile file;
  final DsColors colors;
  final GatewayClient? gateway;

  static final Map<String, Future<Uint8List?>> _cache = {};

  Future<Uint8List?> _bytes() {
    final client = gateway;
    if (client == null || file.kind != ArtifactKind.image) {
      return Future<Uint8List?>.value(null);
    }
    return _cache.putIfAbsent(file.path, () async {
      try {
        final resolved = await gatewayResolvePath(client, file.path);
        final raw = await gatewayReadFileBytes(
          client,
          resolved.rootId,
          resolved.path,
        );
        return Uint8List.fromList(raw);
      } on Exception {
        return null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: colors.bgLayer2,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.borderL1),
      ),
      child: Icon(_iconOf(file.kind), size: 18, color: colors.labelTertiary),
    );
    if (file.kind != ArtifactKind.image || gateway == null) return placeholder;
    return FutureBuilder<Uint8List?>(
      future: _bytes(),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) return placeholder;
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.memory(
            bytes,
            width: 40,
            height: 40,
            fit: BoxFit.cover,
            cacheWidth: 120,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => placeholder,
          ),
        );
      },
    );
  }

  static IconData _iconOf(ArtifactKind kind) => switch (kind) {
    ArtifactKind.image => Icons.image_outlined,
    ArtifactKind.pdf => Icons.picture_as_pdf_outlined,
    ArtifactKind.document => Icons.description_outlined,
    ArtifactKind.spreadsheet => Icons.table_chart_outlined,
    ArtifactKind.slides => Icons.slideshow_outlined,
    ArtifactKind.archive => Icons.folder_zip_outlined,
    ArtifactKind.audio => Icons.audiotrack_outlined,
    ArtifactKind.video => Icons.movie_outlined,
    ArtifactKind.web => Icons.language,
    ArtifactKind.markdown => Icons.article_outlined,
    ArtifactKind.text => Icons.notes_outlined,
    ArtifactKind.other => Icons.insert_drive_file_outlined,
  };
}
