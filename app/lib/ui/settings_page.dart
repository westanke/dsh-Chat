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
import '../bridge/bridge_version.dart';
import '../bridge/credentials.dart';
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
import '../design/tokens.dart';
import 'language_selector.dart';
import 'legal_data_control.dart';
import 'legal_docs.dart';
import 'legal_page.dart';
import 'release_changes.dart';
import 'window_class.dart';
import 'notify_prefs.dart';

part 'settings_bridge.dart';
part 'settings_sections.dart';
part 'settings_workspaces.dart';
part 'settings_diagnostics.dart';
part 'settings_iroh.dart';
part 'settings_legal.dart';
part 'settings_widgets.dart';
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

class SettingsPage extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final c = colors;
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
          builder: (context, _) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.settingsPadH,
              vertical: DsSpacing.settingsPadV,
            ),
            child: Center(
              child: ConstrainedBox(
                // 二级页可读列（§4.16）：手机上就是屏宽，宽窗按 0.9 缩放。
                constraints: BoxConstraints(
                  maxWidth: readableColumnWidth(
                    MediaQuery.sizeOf(context).width,
                  ),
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
                      style: DsTypography.small.copyWith(
                        color: c.labelTertiary,
                      ),
                    ),
                    const SizedBox(height: DsSpacing.settingsSectionGap),
                    _ConnectionSection(colors: c, gateway: gateway),
                    _WorkspacesSection(colors: c, gateway: gateway),
                    _IrohSection(colors: c),
                    _LanguageSection(colors: c),
                    _AppearanceSection(colors: c),
                    _GeneralSection(colors: c),
                    _NotifySection(colors: c),
                    _SendSection(colors: c),
                    _DiagnosticsSection(colors: c),
                    _LegalSection(colors: c),
                    _AboutSection(colors: c),
                    _DisconnectSection(colors: c, onDisconnect: onDisconnect),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
