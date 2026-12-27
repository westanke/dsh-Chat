/// 设置页：纯本地偏好 + 来自 hello 帧的只读连接/设备信息。
///
/// 对照 dsh-companion ui/SettingsScreen.kt，但刻意只做「每条都真实生效」的项：
/// - 服务端设置（命名空间 / 模型 / 插件 / providers）全走 REST /api/v1/settings/*，
///   且设备默认 scope 不含 settings.write，照搬就会变成「一排拨不动的开关」
///   （companion 自己踩过的坑）。因此这里不提供任何服务端写入入口，只在连接区
///   诚实说明其能力与授权前提。
/// - 语言三档 / 配色四套需要完整本地化资源与四套 token，本版本未做，不摆空开关。
/// - 「深度思考 / 智能搜索」chip、点赞/朗读/分享属于仿官方 App 像素的既有 UI，
///   协议 message 帧无对应字段，不在这里伪装成设置项。
///
/// 样式全部走 DsColors / DsTypography / DsSpacing（宪法 §4）；设置页专属色值与
/// 间距在 docs/design-tokens.md §4.4 登记后才在此引用。
/// 宪法 §7 单文件 ≤500 行：分区与通用组件拆到同库的 part 文件，私有成员共享。
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'dart:async';

import '../bridge/asset_cache.dart';
import '../bridge/capabilities.dart';
import '../bridge/bridge_version.dart';
import '../bridge/command_frames.dart' show GatewayCommandFrames;
import '../bridge/credentials.dart';
import '../bridge/kernel_compat.dart';
import '../design/l10n.dart';
import '../bridge/dlog.dart';
import '../bridge/gateway.dart';
import '../bridge/host_connect.dart';
import '../bridge/models.dart';
import '../bridge/iroh.dart';
import '../bridge/notify.dart';
import '../bridge/platform.dart';
import '../bridge/release_check.dart';
import '../bridge/release_notes.dart';
import '../bridge/workspace_manage.dart';
import '../design/app_settings.dart';
import '../bridge/git_frames.dart';
import '../design/tokens.dart';
import 'language_selector.dart';
import 'legal_data_control.dart';
import 'legal_docs.dart';
import 'legal_page.dart';
import 'release_changes.dart';
import 'settings_category.dart';
import 'window_class.dart';
import 'notify_prefs.dart';

part 'settings_bridge.dart';
part 'settings_sections.dart';
part 'settings_workspaces.dart';
part 'settings_git.dart';
part 'settings_diagnostics.dart';
part 'settings_iroh.dart';
part 'settings_legal.dart';
part 'settings_widgets.dart';
part 'settings_capabilities.dart';
part 'settings_update.dart';
part 'settings_notify.dart';

/// 版本展示与更新检查的基准：运行时经 DshPlatform.appVersion() 读构建系统
/// 注入的 versionName+versionCode（Flutter 工具链自动从 app/pubspec.yaml 的
/// version 同步），不再在 Dart 侧写死字符串——2026-11-15 发版号漂移修复
/// （1.0.13+14 写死后实际发到 1.0.14+15 时「关于」页仍是旧号）。
/// 拉不到时 UI 降级显示占位并跳过更新比较，见 settings_update.dart。

/// 子协议与握手协议版本：常量锚点在 bridge/gateway.dart，此处只读展示。
const String _subprotocol = 'dsh-mobile-v1';
const int _helloProtocol = 3;

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.colors,
    required this.gateway,
    required this.onDisconnect,
  });

  final DsColors colors;
  final GatewayClient? gateway;
  final Future<void> Function() onDisconnect;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  /// 当前展开的分类下标（null = 全部收起）。
  ///
  /// 用户 2026-12-12 口径：**同一时刻只允许一个分类展开**；默认展开第一类
  /// （连接与设备，最常改、出问题时第一眼要看的就是它）。
  int? _open = 0;

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return Scaffold(
      backgroundColor: c.bgBase,
      appBar: AppBar(
        backgroundColor: c.bgBase,
        elevation: 0,
        title: Text(
          L10n.tr('settings.s192'),
          style: DsTypography.pageTitle.copyWith(color: c.labelPrimary),
        ),
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: appSettings,
          // 分类树必须在 builder 里构造：放在 build() 外层会被缓存成同一批
          // widget 实例，ListenableBuilder 重建时 Flutter 认为 widget 未变而
          // 跳过子树更新（设置项拨了不动，2026-12-12 踩到过）。
          builder: (context, _) => _buildBody(c),
        ),
      ),
    );
  }

  Widget _buildBody(DsColors c) {
    final categories = <_Category>[
      _Category(
        icon: Icons.link,
        title: L10n.tr('settings.s218'),
        summary: L10n.tr('settings.s219'),
        children: [
          _ConnectionSection(colors: c, gateway: widget.gateway),
          _IrohSection(colors: c),
        ],
      ),
      _Category(
        icon: Icons.folder_outlined,
        title: L10n.tr('settings.s228'),
        summary: L10n.tr('settings.s229'),
        children: [
          _WorkspacesSection(colors: c, gateway: widget.gateway),
          _GitSection(colors: c, gateway: widget.gateway),
        ],
      ),
      _Category(
        icon: Icons.palette_outlined,
        title: L10n.tr('settings.s220'),
        summary: L10n.tr('settings.s221'),
        children: [
          _LanguageSection(colors: c),
          _AppearanceSection(colors: c),
        ],
      ),
      _Category(
        icon: Icons.forum_outlined,
        title: L10n.tr('settings.s222'),
        summary: L10n.tr('settings.s223'),
        children: [
          _GeneralSection(colors: c),
          _SendSection(colors: c),
        ],
      ),
      _Category(
        icon: Icons.notifications_none,
        title: L10n.tr('settings.s224'),
        summary: L10n.tr('settings.s225'),
        children: [_NotifySection(colors: c)],
      ),
      _Category(
        icon: Icons.tune,
        title: L10n.tr('settings.s226'),
        summary: L10n.tr('settings.s227'),
        children: [
          _DiagnosticsSection(colors: c),
          _LegalSection(colors: c),
          _AboutSection(colors: c),
        ],
      ),
      _Category(
        icon: Icons.extension_outlined,
        title: L10n.tr('capability.sectionTitle'),
        summary: L10n.tr('capability.sectionSummary'),
        children: [_CapabilitiesSection(colors: c, gateway: widget.gateway)],
      ),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsPadH,
        vertical: DsSpacing.settingsPadV,
      ),
      child: Center(
        child: ConstrainedBox(
          // 二级页可读列（§4.16）：手机上就是屏宽，宽窗按 0.9 缩放。
          constraints: BoxConstraints(
            maxWidth: readableColumnWidth(MediaQuery.sizeOf(context).width),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                L10n.tr('settings.s192'),
                style: DsTypography.h3.copyWith(color: c.labelPrimary),
              ),
              const SizedBox(height: 4),
              Text(
                L10n.tr('settings.s193'),
                style: DsTypography.small.copyWith(color: c.labelTertiary),
              ),
              const SizedBox(height: DsSpacing.settingsSectionGap),
              for (var i = 0; i < categories.length; i++)
                DsSettingsCategory(
                  colors: c,
                  icon: categories[i].icon,
                  title: categories[i].title,
                  summary: categories[i].summary,
                  expanded: _open == i,
                  onToggle: () => setState(() => _open = _open == i ? null : i),
                  children: categories[i].children,
                ),
              // 断开连接不进分类：它是有副作用的动作，展开层里找它不合适。
              _DisconnectSection(colors: c, onDisconnect: widget.onDisconnect),
            ],
          ),
        ),
      ),
    );
  }
}

/// 分类定义（只在 build 里构造，轻量结构体）。
class _Category {
  const _Category({
    required this.icon,
    required this.title,
    required this.summary,
    required this.children,
  });

  final IconData icon;
  final String title;
  final String summary;
  final List<Widget> children;
}
