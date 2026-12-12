/// 首次启动的隐私政策／用户协议同意门。
///
/// 上架要求（鸿蒙 50104 §7.5、华为审核 Checklist）：首次启动必须以弹窗或
/// 登录页等显著方式提示隐私政策，取得**明确同意**后才可收集信息/联网；
/// 不得默认勾选、不得只用「我知道了」。这里用整屏门禁实现，比弹窗更强：
/// **同意前 `child` 根本不会被构建**，因此 `_AppRoot.initState` 里的自动连接、
/// 更新检查都不会发网络请求——这是这条合规的机检点，改动 main.dart 时别破坏。
///
/// 拒绝 → 直接退出应用（不进入任何界面）；同意 → 写持久化标记，下次不再拦。
/// 政策文本有实质变更时递增 [kLegalVersion] 会让老用户重新确认。
library;

import 'package:flutter/services.dart' show SystemNavigator;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../design/tokens.dart';
import '../design/l10n.dart';
import 'ai_origin_mark.dart';
import 'legal_docs.dart';
import 'legal_page.dart';
import 'window_class.dart';

/// 同意标记的存储键（与 legal_data_control.dart 的撤回逻辑共用一份）。
const String _kConsentKey = kConsentPrefKey;

class ConsentGate extends StatefulWidget {
  const ConsentGate({super.key, required this.builder});

  /// 同意后才构建的真实应用根（连接页/聊天页）。
  final WidgetBuilder builder;

  @override
  State<ConsentGate> createState() => _ConsentGateState();
}

class _ConsentGateState extends State<ConsentGate> {
  /// null = 还在读本地标记（此时既不给正文也不给 child，避免闪屏后弹窗）。
  bool? _agreed;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    String? saved;
    try {
      final sp = await SharedPreferences.getInstance();
      saved = sp.getString(_kConsentKey);
    } catch (_) {
      // 读偏好失败按「未同意」处理：宁可多问一次，不可无同意就联网。
      saved = null;
    }
    if (!mounted) return;
    setState(() => _agreed = saved == kLegalVersion);
  }

  Future<void> _agree() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kConsentKey, kLegalVersion);
    } catch (_) {
      // 写失败也让本次会话继续（用户已明确点同意），下次启动会再问一次。
    }
    if (!mounted) return;
    setState(() => _agreed = true);
  }

  void _refuse() => SystemNavigator.pop();

  void _open(LegalDocKind kind) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LegalPage(
          kind: kind,
          colors: DsColors(Theme.of(context).brightness == Brightness.dark),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final agreed = _agreed;
    if (agreed == null) {
      // 读标记通常 <50ms；给同底色空白，避免白闪。
      return ColoredBox(
        color: DsColors(Theme.of(context).brightness == Brightness.dark).bgBase,
      );
    }
    if (agreed) return widget.builder(context);
    return _ConsentScreen(
      colors: DsColors(Theme.of(context).brightness == Brightness.dark),
      onAgree: _agree,
      onRefuse: _refuse,
      onOpen: _open,
    );
  }
}

class _ConsentScreen extends StatelessWidget {
  const _ConsentScreen({
    required this.colors,
    required this.onAgree,
    required this.onRefuse,
    required this.onOpen,
  });

  final DsColors colors;
  final VoidCallback onAgree;
  final VoidCallback onRefuse;
  final void Function(LegalDocKind) onOpen;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Scaffold(
      backgroundColor: c.bgBase,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.settingsPadH,
              vertical: DsSpacing.settingsPadV,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: readableColumnWidth(MediaQuery.sizeOf(context).width),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    L10n.tr('shell.s19'),
                    style: DsTypography.h2.copyWith(color: c.labelPrimary),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    L10n.tr('shell.s20') + L10n.tr('shell.s21'),
                    style: DsTypography.small.copyWith(
                      color: c.labelSecondary,
                      height: 1.7,
                    ),
                  ),
                  const SizedBox(height: 18),
                  _Bullet(
                    colors: c,
                    icon: Icons.shield_outlined,
                    text: L10n.tr('shell.s22') + L10n.tr('shell.s23'),
                  ),
                  _Bullet(
                    colors: c,
                    icon: Icons.phonelink_lock_outlined,
                    text: L10n.tr('shell.s24') + L10n.tr('shell.s25'),
                  ),
                  _Bullet(
                    colors: c,
                    icon: Icons.smart_toy_outlined,
                    text:
                        L10n.tr('shell.s26') +
                        L10n.tr('shell.s27', {
                          'kAiGeneratedNotice': kAiGeneratedNotice,
                        }),
                  ),
                  _Bullet(
                    colors: c,
                    icon: Icons.gavel_outlined,
                    text: L10n.tr('shell.s28'),
                  ),
                  _Bullet(
                    colors: c,
                    icon: Icons.delete_outline,
                    text: L10n.tr('shell.s29'),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: _DocLink(
                          colors: c,
                          label: L10n.tr('shell.s30'),
                          onTap: () => onOpen(LegalDocKind.privacy),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _DocLink(
                          colors: c,
                          label: L10n.tr('shell.s31'),
                          onTap: () => onOpen(LegalDocKind.agreement),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 28),
                  FilledButton(
                    onPressed: onAgree,
                    style: FilledButton.styleFrom(
                      backgroundColor: c.brand,
                      minimumSize: const Size.fromHeight(48),
                    ),
                    child: Text(
                      L10n.tr('shell.s32'),
                      style: DsTypography.baseStrong.copyWith(color: c.onBrand),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: onRefuse,
                    child: Text(
                      L10n.tr('shell.s33'),
                      style: DsTypography.small.copyWith(
                        color: c.labelTertiary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet({required this.colors, required this.icon, required this.text});

  final DsColors colors;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: c.labelTertiary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: DsTypography.small.copyWith(
                color: c.labelSecondary,
                height: 1.6,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DocLink extends StatelessWidget {
  const _DocLink({
    required this.colors,
    required this.label,
    required this.onTap,
  });

  final DsColors colors;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(44),
        side: BorderSide(color: c.inputBorder),
      ),
      child: Text(label, style: DsTypography.small.copyWith(color: c.brand)),
    );
  }
}
