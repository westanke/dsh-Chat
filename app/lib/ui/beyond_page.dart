/// 比扬云（BeyondNetwork）虚拟网连接页。
///
/// 这是一个**可选**的网络层能力：连上后手机获得 100.64.x.x 虚拟网地址，
/// 从此连接页能经 `EndpointKind.virtualNet` 择优直连桥的 100.64.0.18:3090。
/// 本页只负责账号输入与状态展示，编排在 `bridge/beyond_service.dart`。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/beyond_service.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';

/// 比扬云连接页（从连接页的「虚拟网」入口 push 进来）。
class BeyondPage extends StatefulWidget {
  const BeyondPage({super.key, required this.colors});

  final DsColors colors;

  @override
  State<BeyondPage> createState() => _BeyondPageState();
}

class _BeyondPageState extends State<BeyondPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _baseUrl = TextEditingController(
    text: 'https://api1.beyondnetwork.cn',
  );
  bool _obscure = true;
  bool _remember = true;

  DsColors get c => widget.colors;
  BeyondService get _svc => BeyondService.instance;

  @override
  void initState() {
    super.initState();
    _remember = _svc.remember;
    _applySaved(_svc.saved);
    _svc.load().then((_) {
      if (!mounted) return;
      setState(() => _remember = _svc.remember);
      _applySaved(_svc.saved);
    });
  }

  void _applySaved(BeyondSavedCredentials s) {
    // 用「当前为空」判定回填，不覆盖用户正在输入的内容；
    // 关闭记住时 s 为空账号，回填会把上次记住的账号清掉（符合预期）。
    if (_email.text.isEmpty) _email.text = s.email;
    if (_password.text.isEmpty) _password.text = s.password;
    // baseUrl 构造时已填默认值，所以「空或等于默认值」才算未改过，允许回填。
    if (_baseUrl.text.isEmpty || _baseUrl.text == 'https://api1.beyondnetwork.cn') {
      _baseUrl.text = s.baseUrl;
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _baseUrl.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    FocusScope.of(context).unfocus();
    await _svc.connect(
      credentials: BeyondSavedCredentials(
        email: _email.text.trim(),
        password: _password.text,
        baseUrl: _baseUrl.text.trim().isEmpty
            ? 'https://api1.beyondnetwork.cn'
            : _baseUrl.text.trim(),
      ),
    );
    // 连上虚拟网拿到 IP 后自动回连接页，让用户直接选要连的服务器（2026-12-21 口径）。
    // 失败/中间态留在原页看状态块；mounted 防止 await 期间页面已被 pop 掉。
    if (!mounted) return;
    if (shouldReturnToConnectPage(_svc.state)) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _svc,
      builder: (context, _) {
        final state = _svc.state;
        return Scaffold(
          backgroundColor: c.bgBase,
          appBar: AppBar(
            backgroundColor: c.bgBase,
            elevation: 0,
            iconTheme: IconThemeData(color: c.labelPrimary),
            title: Text(
              L10n.tr('beyond.s10'),
              style: DsTypography.greeting.copyWith(color: c.labelPrimary),
            ),
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    L10n.tr('beyond.s11'),
                    style: DsTypography.small.copyWith(color: c.labelSecondary),
                  ),
                  const SizedBox(height: 20),
                  _field(
                    controller: _email,
                    hint: L10n.tr('beyond.s12'),
                    icon: Icons.mail_outline,
                  ),
                  const SizedBox(height: 12),
                  _field(
                    controller: _password,
                    hint: L10n.tr('beyond.s13'),
                    icon: Icons.lock_outline,
                    obscure: _obscure,
                    suffix: IconButton(
                      icon: Icon(
                        _obscure ? Icons.visibility_off : Icons.visibility,
                        size: 18,
                        color: c.labelTertiary,
                      ),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Switch(
                        value: _remember,
                        activeThumbColor: c.brand,
                        onChanged: (v) {
                          setState(() => _remember = v);
                          unawaited(_svc.setRemember(v));
                        },
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          L10n.tr('beyond.s21'),
                          style: DsTypography.small.copyWith(
                            color: c.labelSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _field(
                    controller: _baseUrl,
                    hint: L10n.tr('beyond.s14'),
                    icon: Icons.link,
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    height: 44,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: c.brand,
                        foregroundColor: c.onBrand,
                      ),
                      onPressed: state.isBusy ? null : _connect,
                      child: state.isBusy
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(L10n.tr('beyond.s15')),
                    ),
                  ),
                  if (state.status == BeyondStatus.connected) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 44,
                      child: OutlinedButton(
                        onPressed: _svc.disconnect,
                        child: Text(L10n.tr('beyond.s16')),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  _statusBlock(state),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _statusBlock(BeyondState state) {
    final color = switch (state.status) {
      BeyondStatus.connected => c.chatStatusOk,
      BeyondStatus.failed => c.danger,
      _ => c.labelSecondary,
    };
    final text = switch (state.status) {
      BeyondStatus.idle => L10n.tr('beyond.s17'),
      BeyondStatus.authenticating ||
      BeyondStatus.startingTun ||
      BeyondStatus.connecting =>
        state.detail.isNotEmpty ? state.detail : L10n.tr('beyond.s18'),
      BeyondStatus.connected =>
        '${L10n.tr('beyond.s19')}${state.tunnelIp.isEmpty ? '' : ' ${state.tunnelIp}'}',
      BeyondStatus.failed => (state.error != null && state.error!.isNotEmpty)
          ? state.error!
          : (state.detail.isNotEmpty ? state.detail : L10n.tr('beyond.s20')),
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.bgLayer1,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: DsTypography.small.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    bool obscure = false,
    Widget? suffix,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      style: DsTypography.base.copyWith(color: c.labelPrimary),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: DsTypography.small.copyWith(color: c.labelTertiary),
        prefixIcon: Icon(icon, size: 18, color: c.labelTertiary),
        suffixIcon: suffix,
        filled: true,
        fillColor: c.bgLayer1,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}
