/// 顶栏「更多」菜单：本地投影面板入口 + 会话导出（从 chat_page.dart 拆出，
/// 避免页面文件越过 AGENTS §7 的 500 行线）。
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design/l10n.dart';
import '../bridge/capabilities.dart';
import '../bridge/capability_gate.dart';
import '../bridge/platform.dart';
import '../design/tokens.dart';
import 'ai_origin_mark.dart';
import 'chat_state.dart';
import 'chat_setup.dart';
import 'device_capabilities_sheet.dart';
import 'session_tabs_sheet.dart';

class ChatOverflowMenu extends StatelessWidget {
  const ChatOverflowMenu({
    super.key,
    required this.colors,
    required this.state,
  });

  final DsColors colors;
  final ChatState state;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return PopupMenuButton<String>(
      tooltip: L10n.tr('chatui.s91'),
      icon: Icon(Icons.more_vert, size: 22, color: c.labelPrimary),
      color: c.settingsSurface,
      onSelected: (value) async {
        switch (value) {
          // 2026-11-22：原来分散的六个面板收进一个可左右滑动的 TAB 容器。
          case 'panels':
            await showSessionTabsSheet(
              context,
              state,
              c,
              onShare: () => _export(context, share: true),
            );
          case 'export':
            await _export(context, share: false);
          case 'share':
            await _export(context, share: true);
          case 'phone':
            // 手机能力（device-tools）：桥只转发调用，真正干活的是本机原生。
            final binder = state.deviceTools;
            if (binder == null) {
              _toast(context, L10n.tr('chatui.s92'));
            } else {
              showDeviceCapabilitiesSheet(context, binder: binder);
            }
          case 'model':
            // 有会话 → 切当前会话的模型；没有会话 → 选一个「接下来要用的模型」
            // （存草稿，建会话后补应用，见 chat_setup.dart）。切完不重拉历史
            // （2026-12-01 真机反馈「切换比较慢」，理由同 chat_page 的斜杠命令）。
            await pickSessionModel(context, state, c);
        }
      },
      itemBuilder: (context) => <PopupMenuEntry<String>>[
        _menuItem(
          'panels',
          Icons.dashboard_customize_outlined,
          L10n.tr('chatui.s93'),
        ),
        // 老桥没有模型目录时「调整模型」不出现：点开也只会弹加载失败。
        if (CapabilityGate.enabled(state.gateway, DsCapabilities.modelCatalog))
          _menuItem('model', Icons.tune, L10n.tr('chatui.s94')),
        if (state.deviceTools != null)
          _menuItem('phone', Icons.phone_iphone, L10n.tr('chatui.s95')),
        if (state.sessionId != null && state.messages.isNotEmpty) ...[
          const PopupMenuDivider(),
          _menuItem('export', Icons.copy_all_outlined, L10n.tr('chatui.s96')),
          _menuItem('share', Icons.share_outlined, L10n.tr('chatui.s97')),
        ],
      ],
    );
  }

  PopupMenuItem<String> _menuItem(String value, IconData icon, String label) =>
      PopupMenuItem<String>(
        value: value,
        child: Row(
          children: [
            Icon(icon, size: 18, color: colors.labelSecondary),
            const SizedBox(width: DsSpacing.chipIconGap),
            Text(
              label,
              style: DsTypography.small.copyWith(color: colors.labelPrimary),
            ),
          ],
        ),
      );

  Future<void> _export(BuildContext context, {required bool share}) async {
    final body = sessionMarkdown(state);
    if (body.trim().isEmpty) return;
    if (share) {
      final ok = await DshPlatform.share(body);
      if (!ok && context.mounted) _toast(context, L10n.tr('chatui.s98'));
      return;
    }
    await Clipboard.setData(ClipboardData(text: body));
    if (context.mounted) _toast(context, L10n.tr('chatui.s3'));
  }

  void _toast(BuildContext context, String text) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }
}

/// 把当前会话导出成 Markdown：只用已落库/流式中的正文，跳过过程组、
/// 错误行与命令回显（那些是运行痕迹，不是对话）。
///
/// 末尾追加 AI 显式标识（[withAiExportMark]）：导出的 Markdown 会脱离应用
/// 界面被复制/分享，按《人工智能生成合成内容标识办法》第四条，导出的文本
/// 须自带显式标识，不能只依赖界面里的角标。
String sessionMarkdown(ChatState state) {
  final buf = StringBuffer();
  final title = state.sessions
      .where((s) => s.id == state.sessionId)
      .map((s) => s.displayTitle)
      .where((t) => t.trim().isNotEmpty)
      .firstOrNull;
  buf.writeln('# ${title ?? '会话'}');
  buf.writeln();
  for (final m in state.messages) {
    final text = m.text.trim();
    if (text.isEmpty) continue;
    switch (m.role) {
      case 'user':
        buf
          ..writeln(L10n.tr('chatui.s99'))
          ..writeln()
          ..writeln(text)
          ..writeln();
      case 'assistant':
        buf
          ..writeln(L10n.tr('chatui.s100'))
          ..writeln()
          ..writeln(text)
          ..writeln();
    }
  }
  return withAiExportMark(buf.toString());
}
