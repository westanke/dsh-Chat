/// 用户气泡里的附件卡（粘贴长文 / 选中的文件）。
///
/// 2026-12-12 真机反馈：「我发出去文件了，我自己看不到」。根因有两层：
/// ① 历史装配把 `type:'file'` 块整个跳过（`ContentParts.from` 只认 text/image/
///   media），纯文件消息连气泡都不出现；② 即使有文字，气泡里也没有任何附件
///   的视觉痕迹。这里补的是第二层：一行「图标 + 文件名 + 大小」的卡。
///
/// 历史里只有引用（`attachmentId` + name + bytes），没有字节 —— 不下载、不发
/// 请求，纯展示；要打开原件由用户在主机侧看。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/content.dart';
import '../design/tokens.dart';

class DsAttachmentCard extends StatelessWidget {
  const DsAttachmentCard({super.key, required this.ref, required this.colors});

  final ContentFileRef ref;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final size = formatAttachmentBytes(ref.bytes);
    return ConstrainedBox(
      constraints: const BoxConstraints(
        maxWidth: DsSpacing.attachmentCardMaxWidth,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.attachmentCardPad,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: colors.userBubbleText.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(DsSpacing.bubbleRadius / 2.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.insert_drive_file_outlined,
              size: DsSpacing.chipIconSize + 2,
              color: colors.userBubbleText.withValues(alpha: 0.8),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    ref.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.caption.copyWith(
                      color: colors.userBubbleText,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (size.isNotEmpty)
                    Text(
                      size,
                      style: DsTypography.caption.copyWith(
                        color: colors.userBubbleText.withValues(alpha: 0.6),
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
