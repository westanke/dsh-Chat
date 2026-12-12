/// 通知设置（对齐 dsh-go 的 notification_settings）：总开关 + 四类事件开关 +
/// 系统权限状态与引导。part of settings_page.dart，共享 _Section/_ActionRow 等私有成员。
part of 'settings_page.dart';

/// 设置页里的「通知」入口行：显示当前能否弹通知，点进去细调。
class _NotifySection extends StatefulWidget {
  const _NotifySection({required this.colors});

  final DsColors colors;

  @override
  State<_NotifySection> createState() => _NotifySectionState();
}

class _NotifySectionState extends State<_NotifySection> {
  NotifyStatus? _status;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final s = await DshNotify.status();
    if (mounted) setState(() => _status = s);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return _Section(
      colors: c,
      title: L10n.tr('settings.s106'),
      children: [
        _ActionRow(
          colors: c,
          icon: Icons.notifications_outlined,
          title: L10n.tr('settings.s106'),
          subtitle: _subtitle(),
          onTap: () async {
            await Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => NotifySettingsPage(colors: c),
              ),
            );
            // 从系统设置回来后刷新权限状态。
            if (mounted) _refresh();
          },
        ),
      ],
    );
  }

  String _subtitle() {
    final s = _status;
    if (s == null) return L10n.tr('settings.s107');
    if (!s.native) return L10n.tr('settings.s108');
    if (!s.permission) return L10n.tr('settings.s109');
    if (!s.enabled) return L10n.tr('settings.s110');
    return NotifyPrefs.instance.enabled
        ? L10n.tr('settings.s111')
        : L10n.tr('settings.s112');
  }
}

/// 通知设置页：偏好开关 + 权限引导（Android 13+ 需运行时权限）。
class NotifySettingsPage extends StatefulWidget {
  const NotifySettingsPage({required this.colors, super.key});

  final DsColors colors;

  @override
  State<NotifySettingsPage> createState() => _NotifySettingsPageState();
}

class _NotifySettingsPageState extends State<NotifySettingsPage> {
  NotifyStatus? _status;

  @override
  void initState() {
    super.initState();
    DshNotify.init();
    DshNotify.ensureChannels();
    _refresh();
  }

  Future<void> _refresh() async {
    final s = await DshNotify.status();
    if (mounted) setState(() => _status = s);
  }

  /// 发一条测试通知：让用户当场确认「权限 + 通道」这条链路是通的。
  Future<void> _sendTest() async {
    final ok = await DshNotify.show(
      NotifyPayload(
        title: L10n.tr('settings.s113'),
        text: L10n.tr('settings.s114'),
        key: 'selftest',
        attention: false,
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? L10n.tr('settings.s115') : L10n.tr('settings.s116')),
      ),
    );
  }

  Future<void> _askPermission() async {
    final ok = await DshNotify.requestPermission();
    await _refresh();
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(L10n.tr('settings.s117'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final prefs = NotifyPrefs.instance;
    final status = _status;
    return Scaffold(
      backgroundColor: c.bgBase,
      appBar: AppBar(
        backgroundColor: c.bgBase,
        elevation: 0,
        title: Text(
          L10n.tr('settings.s106'),
          style: DsTypography.pageTitle.copyWith(color: c.labelPrimary),
        ),
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: prefs,
          builder: (context, _) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.settingsPadH,
              vertical: DsSpacing.settingsPadV,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: readableColumnWidth(
                    MediaQuery.sizeOf(context).width,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Section(
                      colors: c,
                      title: L10n.tr('settings.s118'),
                      children: [
                        _SwitchRow(
                          colors: c,
                          title: L10n.tr('settings.s119'),
                          description: L10n.tr('settings.s120'),
                          value: prefs.enabled,
                          onChanged: prefs.setEnabled,
                        ),
                        _SwitchRow(
                          colors: c,
                          title: L10n.tr('settings.s121'),
                          description: L10n.tr('settings.s122'),
                          value: prefs.done,
                          onChanged: prefs.setDone,
                        ),
                        _SwitchRow(
                          colors: c,
                          title: L10n.tr('settings.s123'),
                          description: L10n.tr('settings.s124'),
                          value: prefs.failed,
                          onChanged: prefs.setFailed,
                        ),
                        _SwitchRow(
                          colors: c,
                          title: L10n.tr('settings.s125'),
                          description: L10n.tr('settings.s126'),
                          value: prefs.approval,
                          onChanged: prefs.setApproval,
                        ),
                        _SwitchRow(
                          colors: c,
                          title: L10n.tr('settings.s127'),
                          description: L10n.tr('settings.s128'),
                          value: prefs.question,
                          onChanged: prefs.setQuestion,
                        ),
                      ],
                    ),
                    const SizedBox(height: DsSpacing.settingsSectionGap),
                    _Section(
                      colors: c,
                      title: L10n.tr('settings.s129'),
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: DsSpacing.settingsCardPadH,
                            vertical: DsSpacing.settingsCardPadV,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                status == null
                                    ? L10n.tr('settings.s130')
                                    : !status.native
                                    ? L10n.tr('settings.s108')
                                    : status.canPost
                                    ? L10n.tr('settings.s131')
                                    : status.permission
                                    ? L10n.tr('settings.s110')
                                    : L10n.tr('settings.s132'),
                                style: DsTypography.base.copyWith(
                                  color: c.labelPrimary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                L10n.tr('settings.s133'),
                                style: DsTypography.caption.copyWith(
                                  color: c.labelTertiary,
                                ),
                              ),
                              if (status != null &&
                                  status.native &&
                                  status.canPost) ...[
                                const SizedBox(height: 10),
                                TextButton(
                                  onPressed: _sendTest,
                                  child: Text(
                                    L10n.tr('settings.s134'),
                                    style: DsTypography.smallStrong.copyWith(
                                      color: c.brand,
                                    ),
                                  ),
                                ),
                              ],
                              if (status != null &&
                                  status.native &&
                                  !status.canPost) ...[
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    if (!status.permission)
                                      TextButton(
                                        onPressed: _askPermission,
                                        child: Text(
                                          L10n.tr('settings.s135'),
                                          style: DsTypography.smallStrong
                                              .copyWith(color: c.brand),
                                        ),
                                      ),
                                    TextButton(
                                      onPressed: () async {
                                        await DshNotify.openSettings();
                                        await _refresh();
                                      },
                                      child: Text(
                                        L10n.tr('settings.s136'),
                                        style: DsTypography.smallStrong
                                            .copyWith(color: c.brand),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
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
