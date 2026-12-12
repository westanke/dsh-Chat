part of 'composer.dart';

// 待发送图片条（2026-12-03 真机反馈）：从输入条第二行的文件名 chip 改成
// 输入条上方的缩略图带 —— chip 只看得见名字、看不见图，选截图时全靠猜。
//
// 三条与这次改动绑死的行为：
//   * 点缩略图 = 看大图（复用字消息图片那套 `openImageViewer`）；
//   * 删除只认右上角那个小叉（命中区 24，不再盖住大半个图面）；
//   * 整条撑满一行再横滑、正向排布，第一张永远贴左边缘（外层 Column 默认居中，
//     不撑满时单张图会被摆在正中间）。
//
// 图片字节在 `ComposerDraftImage.base64` 里（草稿跨会话复用同一份），解一次
// 缓存在 state 里：每次敲键都会 rebuild，逐帧 base64Decode 几 MB 是白烧。

/// 待发送缩略图的 key（第 [index] 张）。给测试用的稳定句柄：
/// 缩略图里没有文件名文本，`find.text` 找不到任何东西。
Key pendingImageKey(int index) => ValueKey<String>('pending-image-$index');

/// 第 [index] 张缩略图上那枚删除叉的 key（与缩略图本身分开命中）。
Key pendingImageRemoveKey(int index) =>
    ValueKey<String>('pending-image-remove-$index');

class _PendingImageStrip extends StatefulWidget {
  const _PendingImageStrip({
    required this.images,
    required this.colors,
    required this.onRemove,
  });

  final List<ComposerDraftImage> images;
  final DsColors colors;
  final ValueChanged<int> onRemove;

  @override
  State<_PendingImageStrip> createState() => _PendingImageStripState();
}

class _PendingImageStripState extends State<_PendingImageStrip> {
  /// 键取 `path`（同一张图可能被选两次，此时是两条记录、两份字节，互不干扰）。
  final Map<String, Uint8List?> _decoded = <String, Uint8List?>{};

  Uint8List? _bytesOf(ComposerDraftImage image) {
    if (_decoded.containsKey(image.path)) return _decoded[image.path];
    Uint8List? bytes;
    try {
      if (image.base64.isNotEmpty) {
        bytes = base64Decode(image.base64);
      }
    } on FormatException {
      // 坏字节：退成占位图标，不让整条输入区跟着抛。
      bytes = null;
    }
    _decoded[image.path] = bytes;
    return bytes;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    if (widget.images.isEmpty) return const SizedBox.shrink();
    return Padding(
      // 与下方输入条之间留一道透气的缝（输入条自带阴影，贴太近会糊成一片）。
      padding: const EdgeInsets.only(bottom: DsSpacing.composerKeyGap),
      child: SizedBox(
        width: double.infinity,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          // 正向排布、左对齐：第一张永远从左边缘露出。老实现 chips 用 reverse，
          // 内容被钉在右端，溢出时先看不见的正是开头。
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < widget.images.length; i++)
                Padding(
                  padding: EdgeInsets.only(
                    right: i == widget.images.length - 1
                        ? 0
                        : DsSpacing.tabChipGap,
                  ),
                  child: _PendingImageTile(
                    key: pendingImageKey(i),
                    index: i,
                    image: widget.images[i],
                    bytes: _bytesOf(widget.images[i]),
                    colors: c,
                    onRemove: () => widget.onRemove(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PendingImageTile extends StatelessWidget {
  const _PendingImageTile({
    super.key,
    required this.index,
    required this.image,
    required this.bytes,
    required this.colors,
    required this.onRemove,
  });

  final int index;
  final ComposerDraftImage image;
  final Uint8List? bytes;
  final DsColors colors;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: DsSpacing.composerImageThumb,
      height: DsSpacing.composerImageThumb,
      child: Stack(
        children: [
          Positioned.fill(
            // 点缩略图看图、点右上角的叉删图：两者分开命中区。
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: bytes == null
                  ? null
                  : () => unawaited(openImageViewer(context, bytes: bytes!)),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(
                  DsSpacing.composerImageThumbRadius,
                ),
                child: bytes == null
                    ? _thumbPlaceholder()
                    : ColoredBox(
                        // 透明 PNG / 加载首帧时先垫一层，免得透出底下的气泡白。
                        color: colors.chipSelectedBg,
                        child: Image.memory(
                          bytes!,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          filterQuality: FilterQuality.low,
                          // 字节是从相册读到的图片，正常解得出；个别损坏文件
                          // 退成占位图标，不让整条输入区跟着抛异常。
                          errorBuilder: (_, _, _) => _thumbPlaceholder(),
                        ),
                      ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: SizedBox(
              width: DsSpacing.composerImageRemoveHit,
              height: DsSpacing.composerImageRemoveHit,
              child: Center(
                child: GestureDetector(
                  key: pendingImageRemoveKey(index),
                  behavior: HitTestBehavior.opaque,
                  onTap: onRemove,
                  child: Semantics(
                    button: true,
                    label: L10n.tr('composer.s57', {'name': image.name}),
                    child: Container(
                      width: DsSpacing.composerImageRemoveSize,
                      height: DsSpacing.composerImageRemoveSize,
                      decoration: BoxDecoration(
                        // 半透明黑底 + 白叉：浅色截图上也看得见。
                        color: const Color(0x99000000),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.close, size: 12, color: colors.onBrand),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _thumbPlaceholder() => ColoredBox(
    color: colors.chipSelectedBg,
    child: Center(
      child: Icon(
        Icons.image_outlined,
        size: DsSpacing.menuIconSize,
        color: colors.labelTertiary,
      ),
    ),
  );
}

/// 粘贴附件的横向条（粘贴长文本转出来的 `.txt`）。
///
/// 没有缩略图可看，只给「文件名 + 大小 + 删除」：用户能确认自己贴了哪一段，
/// 也能在发出前拿掉。
class _PendingAttachmentStrip extends StatelessWidget {
  const _PendingAttachmentStrip({
    required this.attachments,
    required this.colors,
    required this.onRemove,
  });

  final List<TextAttachment> attachments;
  final DsColors colors;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpacing.composerKeyGap),
      child: Wrap(
        spacing: DsSpacing.tabChipGap,
        runSpacing: DsSpacing.tabChipGap,
        children: [
          for (var i = 0; i < attachments.length; i++)
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpacing.chipPadH,
                vertical: DsSpacing.chipIconGap,
              ),
              decoration: BoxDecoration(
                color: c.bgLayer2,
                borderRadius: BorderRadius.circular(DsSpacing.chipRadius),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.attach_file,
                    size: DsSpacing.chipIconSize,
                    color: c.labelSecondary,
                  ),
                  const SizedBox(width: DsSpacing.chipIconGap),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(
                      '${attachments[i].name} · '
                      '${attachmentSizeLabel(attachments[i].bytes.length)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DsTypography.small.copyWith(
                        color: c.labelSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: DsSpacing.chipIconGap),
                  InkWell(
                    key: pendingAttachmentRemoveKey(i),
                    onTap: () => onRemove(i),
                    child: Icon(
                      Icons.close,
                      size: DsSpacing.chipIconSize,
                      color: c.labelTertiary,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 第 [index] 个粘贴附件删除叉的稳定句柄（测试用）。
Key pendingAttachmentRemoveKey(int index) =>
    ValueKey<String>('pending-attachment-remove-$index');
