part of 'settings_page.dart';

// ---------- 连接（只读） ----------

class _ConnectionSection extends StatelessWidget {
  const _ConnectionSection({required this.colors, required this.gateway});

  final DsColors colors;
  final GatewayClient? gateway;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final gw = gateway;
    final base = gw?.baseUrl ?? DshCredentials.baseUrl ?? '';
    final device = gw?.device;
    final deviceName = _deviceName(device);
    final deviceId = _asString(device?['id']);
    final scopes = _scopes(device);
    return _Section(
      colors: c,
      title: L10n.tr('settings.s1'),
      children: [
        if (gw == null)
          _InfoRow(
            colors: c,
            icon: Icons.cloud_off_outlined,
            title: L10n.tr('settings.s2'),
            subtitle: L10n.tr('settings.s3'),
          )
        else ...[
          StreamBuilder<GatewayState>(
            stream: gw.state,
            initialData: gw.currentState,
            builder: (context, snap) => _InfoRow(
              colors: c,
              icon: Icons.cloud_done_outlined,
              title: _stateLabel(snap.data ?? gw.currentState),
              subtitle: base.isEmpty ? L10n.tr('settings.s4') : base,
            ),
          ),
          if (base.startsWith('http://'))
            _WarningBanner(colors: c, text: L10n.tr('settings.s5')),
          _InfoRow(
            colors: c,
            icon: Icons.phone_android_outlined,
            title: deviceName.isEmpty ? 'DSH Bridge' : deviceName,
            subtitle: deviceId.isEmpty ? L10n.tr('settings.s6') : deviceId,
          ),
          _BridgeVersionRow(colors: c, baseUrl: base),
          _SwitchRow(
            colors: c,
            title: L10n.tr('settings.s216'),
            description: L10n.tr('settings.s217'),
            value: appSettings.clientBrief,
            onChanged: appSettings.setClientBrief,
          ),
          if (scopes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpacing.settingsCardPadH,
                vertical: DsSpacing.settingsCardPadV,
              ),
              child: Wrap(
                spacing: DsSpacing.settingsChipGap,
                runSpacing: DsSpacing.settingsChipGap,
                children: [
                  for (final s in scopes) _ScopeChip(colors: c, label: s),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.settingsCardPadH,
              vertical: DsSpacing.settingsCardPadV,
            ),
            child: Text(
              L10n.tr('settings.s7') +
                  L10n.tr('settings.s8') +
                  L10n.tr('settings.s9'),
              style: DsTypography.caption.copyWith(color: c.labelTertiary),
            ),
          ),
        ],
      ],
    );
  }

  static String _deviceName(Map<String, dynamic>? device) =>
      _asString(device?['name']);

  static String _asString(Object? value) => value is String ? value.trim() : '';

  static List<String> _scopes(Map<String, dynamic>? device) {
    final raw = device?['scopes'];
    if (raw is List) {
      return List<String>.unmodifiable(raw.map((e) => e.toString()));
    }
    return const <String>[];
  }

  static String _stateLabel(GatewayState s) => switch (s) {
    GatewayState.idle => L10n.tr('settings.s2'),
    GatewayState.connecting => L10n.tr('settings.s10'),
    GatewayState.ready => L10n.tr('settings.s11'),
    GatewayState.closed => L10n.tr('settings.s12'),
    GatewayState.authFailed => L10n.tr('settings.s13'),
  };
}

// ---------- 语言 ----------

class _LanguageSection extends StatelessWidget {
  const _LanguageSection({required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    return _Section(
      colors: colors,
      title: L10n.tr('lang.section'),
      children: [DsLanguageSegmented(colors: colors)],
    );
  }
}

// ---------- 外观 ----------

class _AppearanceSection extends StatelessWidget {
  const _AppearanceSection({required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final follows = appSettings.fontFollowsSystem;
    return _Section(
      colors: c,
      title: L10n.tr('settings.s14'),
      children: [
        _SegmentedRow<AppThemeMode>(
          colors: c,
          label: L10n.tr('settings.s15'),
          values: AppThemeMode.values,
          selected: appSettings.themeMode,
          labels: {
            AppThemeMode.system: L10n.tr('settings.s16'),
            AppThemeMode.light: L10n.tr('settings.s17'),
            AppThemeMode.dark: L10n.tr('settings.s18'),
          },
          onChanged: appSettings.setThemeMode,
        ),
        _SwitchRow(
          colors: c,
          title: L10n.tr('settings.s19'),
          description: L10n.tr('settings.s20'),
          value: follows,
          onChanged: appSettings.setFontFollowsSystem,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.settingsCardPadH,
            vertical: DsSpacing.settingsCardPadV,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      L10n.tr('settings.s21'),
                      style: DsTypography.base.copyWith(color: c.labelPrimary),
                    ),
                  ),
                  Text(
                    '${appSettings.fontScale.toStringAsFixed(1)}×',
                    style: DsTypography.smallStrong.copyWith(color: c.brand),
                  ),
                ],
              ),
              Slider(
                value: appSettings.fontScale,
                min: 0.8,
                max: 1.5,
                divisions: 7, // 0.8 / 0.9 / … / 1.5，与 companion 的 8 落点一致
                label: appSettings.fontScale.toStringAsFixed(1),
                activeColor: c.brand,
                inactiveColor: c.inputBorder,
                onChanged: follows ? null : appSettings.setFontScale,
              ),
              Text(
                L10n.tr('settings.s22'),
                style: DsTypography.caption.copyWith(color: c.labelTertiary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------- 通用（对照官方 App「通用设置」）----------

class _GeneralSection extends StatelessWidget {
  const _GeneralSection({required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final detail = appSettings.workStepsDetail;
    return _Section(
      colors: c,
      title: L10n.tr('settings.s23'),
      children: [
        _SegmentedRow<WorkStepsDetail>(
          colors: c,
          label: L10n.tr('settings.s24'),
          description: L10n.tr('settings.s25'),
          values: WorkStepsDetail.values,
          selected: detail,
          labels: {
            WorkStepsDetail.concise: L10n.tr('settings.s26'),
            WorkStepsDetail.standard: L10n.tr('settings.s27'),
            WorkStepsDetail.detailed: L10n.tr('settings.s28'),
            WorkStepsDetail.verbose: L10n.tr('settings.s29'),
          },
          onChanged: appSettings.setWorkStepsDetail,
        ),
        _SegmentedRow<CollapseTiming>(
          colors: c,
          label: L10n.tr('settings.s30'),
          description: L10n.tr('settings.s31'),
          values: CollapseTiming.values,
          selected: appSettings.collapseTiming,
          labels: {
            CollapseTiming.completion: L10n.tr('settings.s32'),
            CollapseTiming.nextInput: L10n.tr('settings.s33'),
          },
          onChanged: appSettings.setCollapseTiming,
        ),
        // verbose 从不折叠，「收起后显示的回复」只对可折叠档位有意义。
        if (detail != WorkStepsDetail.verbose)
          _SegmentedRow<FoldedReplies>(
            colors: c,
            label: L10n.tr('settings.s34'),
            description: L10n.tr('settings.s35'),
            values: FoldedReplies.values,
            selected: appSettings.foldedReplies,
            labels: {
              FoldedReplies.all: L10n.tr('settings.s36'),
              FoldedReplies.finalOnly: L10n.tr('settings.s37'),
            },
            onChanged: appSettings.setFoldedReplies,
          ),
        _SwitchRow(
          colors: c,
          title: L10n.tr('settings.s38'),
          description: L10n.tr('settings.s39'),
          value: appSettings.codeWorkView,
          onChanged: appSettings.setCodeWorkView,
        ),
        _SwitchRow(
          colors: c,
          title: L10n.tr('settings.s40'),
          description: L10n.tr('settings.s41'),
          value: appSettings.autoFollow,
          onChanged: appSettings.setAutoFollow,
        ),
      ],
    );
  }
}

// ---------- 发送 ----------

class _SendSection extends StatelessWidget {
  const _SendSection({required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return _Section(
      colors: c,
      title: L10n.tr('settings.s42'),
      children: [
        _SegmentedRow<BusySendMode>(
          colors: c,
          label: L10n.tr('settings.s43'),
          values: BusySendMode.values,
          selected: appSettings.busySendMode,
          labels: {
            BusySendMode.queue: L10n.tr('settings.s44'),
            BusySendMode.steer: L10n.tr('settings.s45'),
          },
          onChanged: appSettings.setBusySendMode,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.settingsCardPadH,
            vertical: DsSpacing.settingsCardPadV,
          ),
          child: Text(
            L10n.tr('settings.s46') + L10n.tr('settings.s47'),
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
          ),
        ),
      ],
    );
  }
}

// ---------- 诊断 ----------

class _AboutSection extends StatefulWidget {
  const _AboutSection({required this.colors});

  final DsColors colors;

  @override
  State<_AboutSection> createState() => _AboutSectionState();
}

class _AboutSectionState extends State<_AboutSection> {
  String? _version; // 运行时读取；null = 还没回来或读取失败（显示占位）

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final v = await DshPlatform.appVersion();
    if (mounted && v != null) setState(() => _version = v);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return _Section(
      colors: c,
      title: L10n.tr('settings.s48'),
      children: [
        _InfoRow(
          colors: c,
          icon: Icons.chat_bubble_outline,
          title: 'DSH Chat',
          subtitle: 'Flutter client for dsh-remote-bridge',
        ),
        _InfoRow(
          colors: c,
          icon: Icons.tag_outlined,
          title: L10n.tr('settings.s49', {'version': _version ?? '…'}),
          subtitle: L10n.tr('settings.s50'),
        ),
        _UpdateCheckRow(colors: c),
        _InfoRow(
          colors: c,
          icon: Icons.cable_outlined,
          title: '$_subprotocol · protocol $_helloProtocol',
          subtitle: L10n.tr('settings.s51'),
        ),
      ],
    );
  }
}

/// 检查新版本（真机反馈 2026-11-04 第 9 项）：拉 Gitee → 失败落 GitHub 的
/// 最新 Release，与 `_appVersion` 比语义化版本；有新版用系统下载器下载 APK
/// （通知栏提示，用户点通知进安装流程）。
