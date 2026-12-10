/// 抽屉底部主机卡片（2026-11-22 对齐 dsh-go `sessions_drawer` 底部一行）：
/// 主机图标 + 设备名 + 「连接服务 · host:port」+ 连接状态点；
/// 右侧两颗按钮：「切换主机」与「设置」（多服务端后两者是不同入口，不能再共用一个齿轮）。
///
/// 点色语义（真机反馈第五轮）：绿点 = 桥连接正常（GatewayState.ready），
/// 红点 = 未连接（connecting/closed/authFailed 等一切非 ready 态）。
/// 整行点「切换主机」——卡片讲的就是当前这台桥，点它换一台最直观。
library;

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';

class SessionsDrawerFooter extends StatelessWidget {
  const SessionsDrawerFooter({
    super.key,
    required this.colors,
    required this.label,
    required this.connectionLabel,
    required this.connected,
    required this.onOpenSettings,
    required this.onSwitchHost,
    required this.onClose,
  });

  final DsColors colors;
  final String label;

  /// 当前连接地址（host:port，来自 ChatState.connectionLabel）。
  final String connectionLabel;

  /// 桥是否连接正常（GatewayState.ready）；false 显示红点。
  final bool connected;
  final VoidCallback onOpenSettings;

  /// 打开主机列表（多服务端切换）。
  final VoidCallback onSwitchHost;

  /// 推挤式抽屉关闭回调（见 SessionsDrawer.onClose 注释）。
  final VoidCallback onClose;

  /// 第二行的文字（288dp 抽屉只有 ~285px 可用，放不下 `host:port` 整段）：
  /// - 回环地址 = 走 iroh 隧道，端口每次启动都变，写「iroh 隧道」；
  /// - 其余只写 host，`3090`（默认端口）不写，避免被截成 `192.168.1.126:...`。
  String get _statusText {
    final parts = connectionLabel.split(':');
    final host = parts.first;
    if (host == '127.0.0.1' || host == 'localhost' || host == '[::1]') {
      return 'iroh 隧道';
    }
    final port = parts.length > 1 ? parts.last : '';
    return port.isEmpty || port == '3090' ? host : '$host:$port';
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        DsSpacing.drawerToolbarPadH,
        8,
        DsSpacing.drawerToolbarPadH,
        10,
      ),
      child: Material(
        color: colors.drawerSearchFill,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            onClose();
            onSwitchHost();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 第一行只放「图标 + 主机名」，把整行宽度让给名字。
                // 之前两颗按钮和名字挤在同一行，288dp 抽屉里 `Def-4C8G11700`
                // 这类名字必被截成 `Def-4C8G1...`。
                Row(
                  children: [
                    SizedBox.square(
                      dimension: DsSpacing.drawerRoundButtonSize,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.chipSelectedBg,
                        ),
                        child: Icon(
                          Icons.computer,
                          size: 18,
                          color: colors.brand,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: DsTypography.base.copyWith(
                          color: colors.labelPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                // 第二行：状态点 + 连接地址，右端两颗入口按钮。
                Row(
                  children: [
                    const SizedBox(width: 2),
                    Container(
                      width: DsSpacing.drawerStatusDot,
                      height: DsSpacing.drawerStatusDot,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: connected
                            ? const Color(0xFF34C759)
                            : const Color(0xFFFF3B30),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        _statusText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: DsTypography.caption.copyWith(
                          color: colors.labelSecondary,
                        ),
                      ),
                    ),
                    // dsh-go 底部还有一颗「四宫格」（应用启动器）——本仓没有应用
                    // 抽屉这种东西，不放占位假入口。两颗按钮是不同入口：
                    // 「切换主机」= 主机列表，「设置」= 设置页。
                    IconButton(
                      tooltip: '切换主机',
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      icon: Icon(
                        Icons.dns_outlined,
                        size: 20,
                        color: colors.labelSecondary,
                      ),
                      onPressed: () {
                        onClose();
                        onSwitchHost();
                      },
                    ),
                    IconButton(
                      tooltip: '设置',
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      icon: Icon(
                        Icons.settings_outlined,
                        size: 20,
                        color: colors.labelSecondary,
                      ),
                      onPressed: () {
                        onClose();
                        onOpenSettings();
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
