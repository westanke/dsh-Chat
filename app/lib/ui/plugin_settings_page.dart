/// 「插件配置」页：列出并编辑内核设置里 `ui-*` / `*locale` 两个命名空间。
///
/// 协议依据见 `bridge/settings_namespaces.dart` 的头注释：读写均走帧。
/// 页面只做三件事：筛出可写命名空间、把当前值摊成 JSON 文本框、保存时发
/// 顶层 diff（`plugin-settings-mutate`，CAS 带 `expectedRevision`）。
///
/// 不做的：不猜「哪个命名空间属于哪个插件」（内核不回归属）、不做 schema 驱动的
/// 表单（内核的 schema 只到 JSON Schema 草案级，手机端渲染出来通常更糟）、
/// 不缓存 —— 每次进页面都重读，因为设置可能被桌面端改过。
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../bridge/gateway.dart';
import '../bridge/settings_namespaces.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';

/// 打开插件配置页；返回 true 表示至少保存过一次。
Future<bool> showPluginSettingsPage(
  BuildContext context, {
  required GatewayClient gateway,
  required DsColors colors,
}) async {
  final saved = await Navigator.of(context).push<bool>(
    MaterialPageRoute<bool>(
      builder: (_) => PluginSettingsPage(gateway: gateway, colors: colors),
    ),
  );
  return saved == true;
}

class PluginSettingsPage extends StatefulWidget {
  const PluginSettingsPage({
    super.key,
    required this.gateway,
    required this.colors,
  });

  final GatewayClient gateway;
  final DsColors colors;

  @override
  State<PluginSettingsPage> createState() => _PluginSettingsPageState();
}

class _PluginSettingsPageState extends State<PluginSettingsPage> {
  bool _loading = true;
  String? _error;
  List<SettingsNamespaceEntry> _entries = const <SettingsNamespaceEntry>[];
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    if (!widget.gateway.settingsWriteAvailable) {
      _loading = false;
      _error = L10n.tr('ui-plugins.s216');
      return;
    }
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final view = await widget.gateway.settingsNamespaces();
      if (!mounted) return;
      setState(() {
        _entries = view.editable;
        _loading = false;
      });
    } on RequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = L10n.tr('ui-plugins.s214', <String, String>{'error': e.message});
      });
    } catch (e) {
      debugPrint('plugin settings load failed: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = L10n.tr('ui-plugins.s214', <String, String>{
          'error': L10n.tr('ui-plugins.s104'),
        });
      });
    }
  }

  Future<void> _edit(SettingsNamespaceEntry entry) async {
    final rawSaved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) =>
          _NamespaceEditor(entry: entry, gateway: widget.gateway, colors: widget.colors),
    );
    if (rawSaved != true || !mounted) return;
    _saved = true;
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_saved);
      },
      child: Scaffold(
        backgroundColor: c.bgBase,
        appBar: AppBar(
          backgroundColor: c.bgBase,
          elevation: 0,
          title: Text(
            L10n.tr('ui-plugins.s211'),
            style: DsTypography.pageTitle.copyWith(color: c.labelPrimary),
          ),
        ),
        body: SafeArea(child: _body(c)),
      ),
    );
  }

  Widget _body(DsColors c) {
    if (_loading) {
      return Center(
        child: SizedBox(
          width: DsSpacing.fabIconSize,
          height: DsSpacing.fabIconSize,
          child: CircularProgressIndicator(
            strokeWidth: DsSpacing.quoteBarWidth,
            color: c.brand,
          ),
        ),
      );
    }
    final error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(DsSpacing.settingsPadH),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                error,
                textAlign: TextAlign.center,
                style: DsTypography.base.copyWith(color: c.labelSecondary),
              ),
              const SizedBox(height: DsSpacing.liGap),
              OutlinedButton(onPressed: _load, child: Text(L10n.tr('ui-plugins.s213'))),
            ],
          ),
        ),
      );
    }
    if (_entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(DsSpacing.settingsPadH),
          child: Text(
            L10n.tr('ui-plugins.s215'),
            textAlign: TextAlign.center,
            style: DsTypography.base.copyWith(color: c.labelSecondary),
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.settingsPadH,
          vertical: DsSpacing.settingsPadV,
        ),
        children: <Widget>[
          Text(
            L10n.tr('ui-plugins.s212'),
            style: DsTypography.small.copyWith(color: c.labelTertiary),
          ),
          const SizedBox(height: DsSpacing.settingsSectionGap),
          for (final entry in _entries)
            Padding(
              padding: const EdgeInsets.only(bottom: DsSpacing.liGap),
              child: ListTile(
                tileColor: c.settingsSurface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: DsSpacing.settingsCardPadH,
                ),
                title: Text(
                  entry.ns,
                  style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
                ),
                subtitle: Text(
                  L10n.tr('ui-plugins.s223', <String, String>{
                    'revision': '${entry.revision}',
                  }),
                  style: DsTypography.small.copyWith(color: c.labelTertiary),
                ),
                trailing: Icon(Icons.edit_outlined, color: c.labelSecondary),
                onTap: () => _edit(entry),
              ),
            ),
        ],
      ),
    );
  }
}

/// 单个命名空间的 JSON 编辑器（对话框）。
class _NamespaceEditor extends StatefulWidget {
  const _NamespaceEditor({
    required this.entry,
    required this.gateway,
    required this.colors,
  });

  final SettingsNamespaceEntry entry;
  final GatewayClient gateway;
  final DsColors colors;

  @override
  State<_NamespaceEditor> createState() => _NamespaceEditorState();
}

class _NamespaceEditorState extends State<_NamespaceEditor> {
  late final TextEditingController _text;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: _pretty(widget.entry.valueMap));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  static String _pretty(Map<String, dynamic> value) {
    const encoder = JsonEncoder.withIndent('  ');
    return encoder.convert(value);
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final Object? decoded;
      try {
        decoded = jsonDecode(_text.text);
      } on FormatException catch (e) {
        setState(() {
          _error = L10n.tr('ui-plugins.s220', <String, String>{
            'error': e.message,
          });
          _saving = false;
        });
        return;
      }
      if (decoded is! Map) {
        setState(() {
          _error = L10n.tr('ui-plugins.s221');
          _saving = false;
        });
        return;
      }
      final next = Map<String, dynamic>.from(decoded);
      final ops = settingsNamespaceDiff(widget.entry.valueMap, next);
      if (ops.isEmpty) {
        if (!mounted) return;
        Navigator.of(context).pop(false);
        return;
      }
      await widget.gateway.mutateSettingsNamespace(entry: widget.entry, ops: ops);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on RequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = _conflict(e) ? L10n.tr('ui-plugins.s222') : e.message;
      });
    } catch (e) {
      debugPrint('plugin settings save failed: $e');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = L10n.tr('ui-plugins.s104');
      });
    }
  }

  /// CAS 冲突：桥/内核给 409 或 revision 相关错误码时换成「别处改过了」。
  static bool _conflict(RequestException e) {
    final code = e.code.toUpperCase();
    return code.contains('CONFLICT') ||
        code.contains('REVISION') ||
        code.contains('409');
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return AlertDialog(
      backgroundColor: c.bgLayer1,
      title: Text(
        L10n.tr('ui-plugins.s224', <String, String>{'ns': widget.entry.ns}),
        style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
      ),
      content: SizedBox(
        width: MediaQuery.sizeOf(context).width * 0.9,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Flexible(
              child: TextField(
                controller: _text,
                maxLines: 12,
                minLines: 6,
                style: DsTypography.inlineCode.copyWith(
                  fontFamily: DsTypography.codeFamily,
                  color: c.labelPrimary,
                ),
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  errorText: _error,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: Text(L10n.tr('ui-plugins.s108')),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(L10n.tr('ui-plugins.s217')),
        ),
      ],
    );
  }
}
