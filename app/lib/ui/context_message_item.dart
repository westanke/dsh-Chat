/// 注入上下文折叠块（DSH `user/message` 的 `data.source.kind != 'user'`）。
///
/// 桌面端 WebUI 把这类消息渲染成可折叠的「上下文」注入行
/// （`dsh-client-ui-chat` 的 `ContextInjectionRow`：折叠态一行摘要、点开看正文，
/// producer 显示 kind 名如 `runtime-context`）。手机端原先整条丢弃，用户完全
/// 看不到模型实际收到的上下文；2026-12-29 需求：全部显示为默认折叠的一行。
///
/// 样式全部复用既有 token（无新增色值/字号/间距）：折叠头 `DsTypography.small`
/// 染 `labelSecondary`，展开正文等宽小字 `codeBlock`+`codeFamily` 放在
/// `mdCodeBlockBg` 上、`settingsCardRadius` 圆角；长正文走 `DsClampedText`，
/// 卡片内不嵌滚动（宪法 §7 第 5 条）。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/models.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';
import 'clamped_text.dart';

/// 一条注入上下文的可折叠块；默认折叠，点标题展开。
class ContextMessageItem extends StatefulWidget {
  const ContextMessageItem({
    super.key,
    required this.message,
    required this.colors,
  });

  final ChatMessage message;
  final DsColors colors;

  @override
  State<ContextMessageItem> createState() => _ContextMessageItemState();
}

class _ContextMessageItemState extends State<ContextMessageItem> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    final c = widget.colors;
    final kind = m.contextSource?.kind ?? '';
    final title = L10n.tr('chatui.s115', {'kind': kind});
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          expanded: _expanded,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _expanded = !_expanded),
            child: Container(
              constraints: const BoxConstraints(
                minHeight: DsSpacing.processRowHeight,
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpacing.chipIconGap,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: DsSpacing.processIconSize,
                    color: c.labelSecondary,
                  ),
                  const SizedBox(width: DsSpacing.chipIconGap),
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DsTypography.small.copyWith(
                        color: c.labelSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              DsSpacing.thinkHMargin,
              DsSpacing.liGap,
              DsSpacing.thinkHMargin,
              DsSpacing.liGap,
            ),
            child: Container(
              padding: const EdgeInsets.all(DsSpacing.codeBlockPad),
              decoration: BoxDecoration(
                color: c.mdCodeBlockBg,
                borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
              ),
              child: DsClampedText(
                text: m.text,
                style: DsTypography.codeBlock.copyWith(
                  fontFamily: DsTypography.codeFamily,
                  color: c.mdCodeBlockText,
                ),
                maxHeight: DsSpacing.ioSectionMaxHeight,
                actionColor: c.brand,
              ),
            ),
          ),
      ],
    );
  }
}
