/// 多服务端：抽屉「切换主机」的选择表。
///
/// 两类条目放在同一张表里：本机**已配对**的桥（有设备令牌，点了直接切），
/// 以及同一 Gitee 账号下**发现但还没配对**的桥（点了先自动配对再切）。
/// 以前只列本地记录，用户刚在连接页发现第二台，抽屉里却看不见 —— 只能再走一遍配对流程。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/gitee_account.dart';
import '../bridge/hosts.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';

/// 一次选择：切到已配对的主机 / 配对并切到发现的桥 / 移除 / 添加。
class HostChoice {
  const HostChoice.switchTo(DshHost this.host)
    : discovered = null,
      remove = false,
      add = false;
  const HostChoice.pair(GiteeDiscovery this.discovered)
    : host = null,
      remove = false,
      add = false;
  const HostChoice.remove(DshHost this.host)
    : discovered = null,
      remove = true,
      add = false;
  const HostChoice.add()
    : host = null,
      discovered = null,
      remove = false,
      add = true;

  final DshHost? host;
  final GiteeDiscovery? discovered;
  final bool remove;
  final bool add;
}

/// 列表里显示的地址：去掉协议前缀，隧道地址带端口也还能认出来。
String hostAddressLabel(String baseUrl) =>
    baseUrl.replaceFirst(RegExp(r'^https?://'), '');

/// 发现条目是不是「本机已经配对过的那台桥」。
///
/// 认地址而不是认文件名：老桥的清单是共用的 `state.json`，按路径比会把所有旧桥
/// 都当成同一台；同一台桥换过地址时，候选表里仍会留有它上次的地址。
bool sameBridge(DshHost host, GiteeDiscovery found) {
  if (host.rendezvousPath != null &&
      found.manifestPath != null &&
      host.rendezvousPath == found.manifestPath &&
      found.manifestPath != 'state.json') {
    return true;
  }
  for (final address in found.addresses) {
    if (host.candidates.contains(address.trim())) return true;
  }
  return false;
}

/// 账号下发现、但本机还没配对的桥（已配对的不重复列）。
List<GiteeDiscovery> unpairedDiscoveries(
  List<DshHost> hosts,
  List<GiteeDiscovery> discovered,
) => [
  for (final d in discovered)
    if (!hosts.any((h) => sameBridge(h, d))) d,
];

/// 弹出主机列表；返回 null 表示用户取消。
Future<HostChoice?> showHostPicker(
  BuildContext context, {
  required DsColors colors,
  required List<DshHost> hosts,
  required List<GiteeDiscovery> discovered,
  String? currentBaseUrl,
}) {
  final extra = unpairedDiscoveries(hosts, discovered);
  return showModalBottomSheet<HostChoice>(
    context: context,
    backgroundColor: colors.bgLayer1,
    showDragHandle: true,
    builder: (sheet) {
      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 12),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 4),
              child: Text(
                L10n.tr('sessions.s72'),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: colors.labelPrimary,
                ),
              ),
            ),
            if (hosts.isEmpty && extra.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
                child: Text(
                  L10n.tr('sessions.s92'),
                  style: TextStyle(fontSize: 13, color: colors.labelTertiary),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                  extra.isEmpty
                      ? L10n.tr('sessions.s93', {'count': hosts.length})
                      : L10n.tr('sessions.s94', {
                          'paired': hosts.length,
                          'extra': extra.length,
                        }),
                  style: TextStyle(fontSize: 13, color: colors.labelTertiary),
                ),
              ),
            for (final h in hosts) _hostTile(sheet, colors, h, currentBaseUrl),
            for (final d in extra) _discoveredTile(sheet, colors, d),
            ListTile(
              leading: Icon(Icons.add, color: colors.labelSecondary),
              title: Text(
                L10n.tr('sessions.s95'),
                style: TextStyle(color: colors.labelPrimary),
              ),
              onTap: () => Navigator.of(sheet).pop(const HostChoice.add()),
            ),
          ],
        ),
      );
    },
  );
}

Widget _hostTile(
  BuildContext sheet,
  DsColors colors,
  DshHost host,
  String? currentBaseUrl,
) {
  final current =
      currentBaseUrl != null && host.candidates.contains(currentBaseUrl.trim());
  return ListTile(
    leading: Icon(Icons.dns_outlined, color: colors.labelSecondary),
    title: Row(
      children: [
        Flexible(
          child: Text(
            host.displayName.isEmpty ? 'DSH Bridge' : host.displayName,
            style: TextStyle(color: colors.labelPrimary),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (current)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Text(
              L10n.tr('sessions.s96'),
              style: TextStyle(fontSize: 12, color: colors.brand),
            ),
          ),
      ],
    ),
    subtitle: Text(
      hostAddressLabel(host.baseUrl),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: colors.labelSecondary),
    ),
    trailing: IconButton(
      tooltip: L10n.tr('sessions.s97'),
      icon: Icon(Icons.delete_outline, color: colors.labelTertiary),
      onPressed: () => Navigator.of(sheet).pop(HostChoice.remove(host)),
    ),
    onTap: () => Navigator.of(sheet).pop(HostChoice.switchTo(host)),
  );
}

Widget _discoveredTile(
  BuildContext sheet,
  DsColors colors,
  GiteeDiscovery found,
) {
  final detail = [
    if (found.deviceName.isEmpty)
      L10n.tr('sessions.s98')
    else
      L10n.tr('sessions.s99'),
    if (found.bridgeVersion.isNotEmpty)
      L10n.tr('sessions.s100', {'version': found.bridgeVersion}),
    L10n.tr('sessions.s101', {'count': found.addresses.length}),
    if (found.irohTicket != null) 'iroh',
  ].join(' · ');
  return ListTile(
    leading: Icon(Icons.cloud_outlined, color: colors.labelSecondary),
    title: Text(
      found.deviceName.isEmpty ? 'DSH Bridge' : found.deviceName,
      style: TextStyle(color: colors.labelPrimary),
      overflow: TextOverflow.ellipsis,
    ),
    subtitle: Text(
      detail,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: colors.labelSecondary),
    ),
    trailing: Icon(Icons.bolt, size: 16, color: colors.labelTertiary),
    onTap: () => Navigator.of(sheet).pop(HostChoice.pair(found)),
  );
}
