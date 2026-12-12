part of 'settings_page.dart';

// ---------- iroh 隧道（实验性第二通道） ----------

/// 「连接」区里的 iroh 分区（2026-12-09 用户要求：保留现有连接全部功能，
/// 只给 iroh 加一个是否启用的开关）。
///
/// 为什么放在连接区而不是单开一页：它换的是「连到桥的那条路」，
/// 与上面的地址/状态是同一件事的两条通道；开关关着时这一区只剩一行说明。
class _IrohSection extends StatelessWidget {
  const _IrohSection({required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return _Section(
      colors: c,
      title: L10n.tr('settings.s60'),
      children: [
        _SwitchRow(
          colors: c,
          title: L10n.tr('settings.s61'),
          description: L10n.tr('settings.s62'),
          value: appSettings.irohEnabled,
          onChanged: (v) {
            appSettings.setIrohEnabled(v);
            // 关掉时要真的停掉 sidecar，否则它还占着中继与端口。
            if (!v) unawaited(stopIrohTunnel());
          },
        ),
        _ActionRow(
          colors: c,
          icon: Icons.router_outlined,
          title: L10n.tr('settings.s63'),
          subtitle: _relayLabel(
            appSettings.irohRelayMode,
            appSettings.irohRelayUrl,
          ),
          onTap: () => _editRelay(context),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.settingsCardPadH,
            vertical: DsSpacing.settingsCardPadV,
          ),
          child: Text(
            L10n.tr('settings.s64') +
                L10n.tr('settings.s65') +
                L10n.tr('settings.s66'),
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
          ),
        ),
      ],
    );
  }

  static String _relayLabel(String mode, String url) {
    switch (mode) {
      case 'custom':
        return url.isEmpty
            ? L10n.tr('settings.s67')
            : L10n.tr('settings.s68', {'url': url});
      case 'off':
        return L10n.tr('settings.s69');
      default:
        return L10n.tr('settings.s70');
    }
  }

  Future<void> _editRelay(BuildContext context) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(L10n.tr('settings.s71')),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'ap'),
            child: Text(L10n.tr('settings.s72')),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'off'),
            child: Text(L10n.tr('settings.s73')),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'custom'),
            child: Text(L10n.tr('settings.s74')),
          ),
        ],
      ),
    );
    if (choice == null) return;
    if (choice != 'custom') {
      appSettings.setIrohRelay(choice, appSettings.irohRelayUrl);
      return;
    }
    if (!context.mounted) return;
    // 控制器归对话框自己持有（旧写法把它留在外面，既漏 dispose，
    // 也埋着「弹窗退场时控制器已被释放」的雷，见 queue_dock.dart 同款注释）。
    final url = await showDialog<String>(
      context: context,
      builder: (_) => _RelayUrlDialog(initial: appSettings.irohRelayUrl),
    );
    if (url == null) return;
    if (!validIrohRelayUrl(url)) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(L10n.tr('settings.s78'))));
      return;
    }
    appSettings.setIrohRelay('custom', url);
    // 换 relay 等于换一条连接路径：停掉旧的 sidecar，下次连接按新设置重建。
    unawaited(stopIrohTunnel());
  }
}

/// 自定义 relay 地址的对话框：控制器随对话框生命周期走。
class _RelayUrlDialog extends StatefulWidget {
  const _RelayUrlDialog({required this.initial});

  final String initial;

  @override
  State<_RelayUrlDialog> createState() => _RelayUrlDialogState();
}

class _RelayUrlDialogState extends State<_RelayUrlDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(L10n.tr('settings.s75')),
    content: TextField(
      controller: _controller,
      autofocus: true,
      keyboardType: TextInputType.url,
      decoration: const InputDecoration(hintText: 'https://relay.example.com'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(L10n.tr('settings.s76')),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, _controller.text.trim()),
        child: Text(L10n.tr('settings.s77')),
      ),
    ],
  );
}
