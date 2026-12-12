/// 启动时检查更新，有新版就弹「是否下载」（用户 2026-11-22 第 3 项需求）。
///
/// 背景：`release_check.dart` 早就能查 Gitee/GitHub Release，但入口只在设置页
/// 里静默检查一次、只改一行副标题——用户不点设置就永远不知道有新版本。
/// 这里把它提到启动路径：发现新版直接弹对话框，问「是否下载」。
///
/// 打扰控制：同一版本点「稍后」后不再弹（`update.skippedVersion`），
/// 下次发版（tag 变了）重新提示。下载走原生 DownloadManager（零权限），
/// 完成后自动拉起安装（与设置页同一套平台通道）。
library;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../bridge/dlog.dart';
import '../bridge/platform.dart';
import '../bridge/release_check.dart';
import '../bridge/release_notes.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'release_changes.dart';

/// 用户点过「稍后」的版本 tag；同 tag 不再打扰。
const updateSkippedKey = 'update.skippedVersion';

/// 本机版本三段的纯函数（`1.0.27+28` → [1,0,27]；脏值按段补 0）。
List<int> versionPartsOf(String version) {
  final core = version.split('+').first.split('.');
  return [
    for (var i = 0; i < 3; i++)
      i < core.length ? int.tryParse(core[i]) ?? 0 : 0,
  ];
}

/// 是否需要提示更新（纯逻辑，便于单测）。
bool shouldPromptUpdate({
  required String localVersion,
  required ReleaseInfo latest,
  String? skippedTag,
}) {
  if (localVersion.isEmpty || skippedTag == latest.tag) return false;
  return isNewerVersion(latest.versionParts, versionPartsOf(localVersion));
}

/// 启动后调用（须在 Navigator 就绪后，一般由 `addPostFrameCallback` 触发）。
/// 静默失败：网络不通/版本读不到都不打扰启动流程。
///
/// 2026-11-25 三端口径：
/// - Android：走系统 DownloadManager 下载 APK，完成后自动拉起安装；
/// - 鸿蒙：不能自更新（应用市场审核制），只提示「去应用市场更新」，不弹下载框；
/// - iOS：同样只能去 App Store，同样只提示。
Future<void> checkUpdateOnLaunch(BuildContext context) async {
  if (!DshPlatform.supportsInAppUpdate) {
    // 非 Android：不能自更新（鸿蒙走 AppGallery、iOS 走 App Store），
    // 不在启动时打扰——设置页「检查更新」会给出对应的提示文案。
    return;
  }
  final local = await DshPlatform.appVersion();
  if (local == null || local.isEmpty) return;
  final ReleaseInfo latest;
  try {
    latest = await fetchLatestRelease();
  } on Exception catch (e) {
    DshLog.w('update check failed: $e');
    return;
  }
  final prefs = await SharedPreferences.getInstance();
  if (!shouldPromptUpdate(
    localVersion: local,
    latest: latest,
    skippedTag: prefs.getString(updateSkippedKey),
  )) {
    return;
  }
  if (!context.mounted) return;
  final changes = await fetchReleaseChanges(latest.tag);
  if (!context.mounted) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => UpdatePromptDialog(
      latest: latest,
      localVersion: local,
      colors: DsColors(Theme.of(dialogContext).brightness == Brightness.dark),
      changes: changes,
    ),
  );
  if (ok != true) {
    await prefs.setString(updateSkippedKey, latest.tag);
    return;
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => UpdateDownloadDialog(
      release: latest,
      colors: DsColors(Theme.of(dialogContext).brightness == Brightness.dark),
    ),
  );
}

class UpdatePromptDialog extends StatelessWidget {
  const UpdatePromptDialog({
    super.key,
    required this.latest,
    required this.localVersion,
    required this.colors,
    this.changes = const [],
  });

  final ReleaseInfo latest;
  final String localVersion;
  final DsColors colors;

  /// 「本次更新」变更清单（取不到就是空，不显示该区块）。
  final List<String> changes;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final size = latest.size;
    final sizeText = size == null
        ? ''
        : ' · ${(size / 1048576).toStringAsFixed(1)}MB';
    final notes = _shortNotes(latest.notes);
    return AlertDialog(
      backgroundColor: c.settingsSurface,
      title: Text(
        L10n.tr('ui-misc.s1', {'tag': latest.tag}),
        style: DsTypography.h4.copyWith(color: c.labelPrimary),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              L10n.tr('ui-misc.s2', {
                'version': localVersion.split('+').first,
                'tag': latest.tag,
                'size': sizeText,
              }),
              style: DsTypography.small.copyWith(color: c.labelSecondary),
            ),
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                notes,
                style: DsTypography.caption.copyWith(color: c.labelTertiary),
              ),
            ],
            if (changes.isNotEmpty) ...[
              const SizedBox(height: 12),
              ReleaseChangesSection(colors: c, changes: changes),
            ],
            const SizedBox(height: 10),
            Text(
              L10n.tr('ui-misc.s3'),
              style: DsTypography.caption.copyWith(color: c.labelTertiary),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(
            L10n.tr('ui-misc.s4'),
            style: DsTypography.small.copyWith(color: c.labelSecondary),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            L10n.tr('ui-misc.s5'),
            style: DsTypography.smallStrong.copyWith(color: c.brand),
          ),
        ),
      ],
    );
  }

  /// 发布正文压成一段纯文本（Markdown 标记只做最小清理），最多 240 字。
  String _shortNotes(String? raw) {
    if (raw == null) return '';
    final flat = raw
        .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
        .replaceAll(RegExp(r'[#>*`|-]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return flat.length <= 240 ? flat : '${flat.substring(0, 240)}…';
  }
}

/// 下载进度对话框：创建任务 → 每秒轮询 → 成功顺手拉起安装。
class UpdateDownloadDialog extends StatefulWidget {
  const UpdateDownloadDialog({
    required this.release,
    required this.colors,
    super.key,
  });

  final ReleaseInfo release;
  final DsColors colors;

  @override
  State<UpdateDownloadDialog> createState() => _UpdateDownloadDialogState();
}

class _UpdateDownloadDialogState extends State<UpdateDownloadDialog> {
  double? _pct;
  String _status = L10n.tr('ui-misc.s6');
  bool _finished = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final id = await DshPlatform.downloadApk(
      widget.release.apkUrl,
      widget.release.apkName,
    );
    if (!mounted) return;
    if (id <= 0) {
      setState(() {
        _status = L10n.tr('ui-misc.s7');
        _failed = true;
      });
      return;
    }
    setState(() => _status = L10n.tr('ui-misc.s8'));
    while (mounted) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted) return;
      final st = await DshPlatform.downloadStatus(id);
      if (!mounted) return;
      if (st == null) {
        setState(() {
          _status = L10n.tr('ui-misc.s9');
          _failed = true;
        });
        return;
      }
      final status = st['status'] ?? 0;
      if (status == 8) {
        final launched = await DshPlatform.installApk(id);
        if (!mounted) return;
        setState(() {
          _status = launched ? L10n.tr('ui-misc.s10') : L10n.tr('ui-misc.s11');
          _pct = 1;
          _finished = true;
        });
        return;
      }
      if (status == 16) {
        setState(() {
          _status = L10n.tr('ui-misc.s12');
          _failed = true;
        });
        return;
      }
      final total = st['total'] ?? 0;
      final done = st['bytes'] ?? 0;
      setState(() {
        _pct = total > 0 ? (done / total).clamp(0.0, 1.0) : null;
        _status = total > 0
            ? L10n.tr('ui-misc.s13', {'percent': done * 100 ~/ total})
            : L10n.tr('ui-misc.s14', {'kb': done ~/ 1024});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return AlertDialog(
      backgroundColor: c.settingsSurface,
      title: Text(
        _finished
            ? L10n.tr('ui-misc.s15')
            : L10n.tr('ui-misc.s16', {'tag': widget.release.tag}),
        style: DsTypography.h4.copyWith(color: c.labelPrimary),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!_failed) ...[
            LinearProgressIndicator(
              value: _finished ? 1.0 : _pct,
              minHeight: 6,
              backgroundColor: c.bgLayer1,
              color: c.brand,
            ),
            const SizedBox(height: 10),
          ],
          Text(
            _status,
            style: DsTypography.small.copyWith(
              color: _failed ? c.danger : c.labelSecondary,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            _finished || _failed
                ? L10n.tr('ui-misc.s17')
                : L10n.tr('ui-misc.s18'),
            style: DsTypography.smallStrong.copyWith(color: c.labelPrimary),
          ),
        ),
      ],
    );
  }
}
