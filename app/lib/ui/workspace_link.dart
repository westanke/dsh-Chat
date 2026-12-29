/// 消息正文里的「链接」出口：
/// - `http/https` 交给系统浏览器（`md_view.dart` 已有逻辑，这里不重复）；
/// - 工作区文件路径（绝对路径 / 相对会话 cwd 的路径 / `file://`）→ 全屏查看页。
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../bridge/asset_cache.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'chat_state.dart';
import 'image_viewer.dart';
import 'md_image.dart';
import 'md_viewer.dart';

/// 常见可读文本扩展名：命中这些才当作「工作区文件」去打开。
const List<String> kReadableExtensions = [
  '.md',
  '.markdown',
  '.txt',
  '.json',
  '.yaml',
  '.yml',
  '.dart',
  '.ts',
  '.tsx',
  '.jsx',
  '.js',
  '.rs',
  '.go',
  '.py',
  '.kt',
  '.java',
  '.c',
  '.cpp',
  '.h',
  '.sh',
  '.log',
  '.csv',
  '.html',
  '.css',
  '.xml',
  '.toml',
  '.ini',
];

/// 末尾的 `#L12` / `#L12-L34` 片段（大小写不敏感；行范围第二段常也带 `L`）。
final RegExp _hashLineSuffix = RegExp(r'#L\d+(?:-L?\d+)?$', caseSensitive: false);

/// 末尾的 `:12` / `:12-34`（行号或行范围）。
final RegExp _colonLineSuffix = RegExp(r':\d+(?:-\d+)?$');

/// 行尾标点（正文常把路径写在句子里），与 [workspacePathOf] 同口径。
final RegExp _trailingPunct = RegExp(r'''[.,;:)\]}'"]+$''');

/// 链接目标的前置清理：trim → 去 scheme（非 file 返回 null）→ 剥行尾标点。
/// 返回清洗后的串；空串或含 `://`（非 file 且已处理）返回 null。
String? _cleanLinkTarget(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final scheme = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*)://').firstMatch(text);
  String path = text;
  if (scheme != null) {
    if (scheme.group(1)!.toLowerCase() != 'file') return null;
    path = Uri.tryParse(text)?.toFilePath() ?? text.substring(7);
  }
  if (path.contains('://')) return null;
  path = path.replaceAll(_trailingPunct, '');
  return path.isEmpty ? null : path;
}

/// 剥掉链接目标末尾的**位置后缀**，只留文件路径。
///
/// 模型引用源码/文档时几乎总带位置：`src/iroh.tsx#L26`、`README.md#L235-L237`、
/// `lib.rs#L197-L203`、编译器风格 `src/a.ts:12:5`。这些后缀**不是路径的一部分**，
/// 直接丢给 `root-resolve` 帧会被回 404（FILE_404），界面报「文件不在授权目录内」——
/// 用户看到的就是「客户端不支持打开这样的文件格式」，而文件本身明明存在
/// （鸿蒙真机 2026-12-19 反馈，截图标题正是带 `#L26` 的文件名）。
///
/// 只认两种确定形态（`:数字` / `#L数字`），与姊妹仓 dsh-companion /
/// dsh-companion-harmony 的 `stripLocationSuffix()` 同口径；不做泛化猜测
/// （文件名里真带冒号的极罕见，猜错把路径改坏的代价比漏剥一次高）。
/// 网页锚点（`https://e.com/a#L1`）与端口（`http://host:8080`）在调用方的
/// scheme 分支先行返回，不经过这里，所以不会被剥。
String stripLocationSuffix(String path) {
  var out = path;
  final hash = _hashLineSuffix.firstMatch(out);
  if (hash != null) out = out.substring(0, hash.start);
  // 循环两次：`file.ts:12:5` 是「行:列」两段，一次只剥得掉最后一个。
  for (var i = 0; i < 2; i++) {
    final colon = _colonLineSuffix.firstMatch(out);
    if (colon == null) break;
    // 剥完不能把路径剥成空串（目标本身是 `:12`），那样只会换个错误再报一次。
    if (colon.start == 0) break;
    out = out.substring(0, colon.start);
  }
  return out;
}

/// 从链接目标里解析**位置后缀的起始/结束行**（1 基）；没有位置后缀返回 null。
///
/// 与 [stripLocationSuffix] 共用同一套清洗与正则，保证「能剥就能定位」：
/// 先清洗目标 → 剥壳 → 用「原串减去剥壳结果」得到后缀串 → 从后缀里取数字。
/// - `#L26` → start=26；`#L235-L237` → start=235, end=237；`#l7` → 7
/// - `:12` → 12；`:12-34` → 12/34；`:12:5`（行:列）→ 12，第二个数是列不当结束行
({int start, int? end})? locationOf(String raw) {
  final cleaned = _cleanLinkTarget(raw);
  if (cleaned == null) return null;
  final stripped = stripLocationSuffix(cleaned);
  if (stripped.length == cleaned.length) return null; // 没有位置后缀
  final suffix = cleaned.substring(stripped.length);
  final nums = RegExp(r'\d+')
      .allMatches(suffix)
      .map((m) => int.tryParse(m.group(0)!))
      .whereType<int>()
      .toList();
  if (nums.isEmpty) return null;
  // `:12:5` 的两个数字是「行:列」，中间是冒号；只有含 `-` 时第二个才是结束行。
  final end = suffix.contains('-') && nums.length >= 2 ? nums[1] : null;
  return (start: nums.first, end: end);
}

/// 把消息里的链接解析成「可 resolve 的工作区路径」；不是文件路径就返回 null。
///
/// 判据（顺序即优先级）：
/// 1. 带 scheme（`http://` 等）→ null，交给浏览器；
/// 2. `file://` → 去掉 scheme 当前缀；
/// 3. 绝对路径（POSIX `/…`、Windows `C:\…`、UNC `\\…`）→ 直接用；
/// 4. 相对路径：**必须命中 [kReadableExtensions]**，且给了 [cwd] 才拼；
///    否则一律 null（避免把 `a/b` 这种正文片段误当文件）。
String? workspacePathOf(String raw, {String? cwd}) {
  // 1) scheme / 行尾标点清洗（非 file scheme 在这里就返回 null）。
  final path0 = _cleanLinkTarget(raw);
  if (path0 == null) return null;
  String path = path0;

  // 剥掉行号/位置后缀（先剥行尾标点，再剥位置后缀：标点在后缀之外时才剥得到）。
  // 不剥的话 `iroh.tsx#L26` 整条被当路径送去 resolve → 404「文件不在授权目录内」。
  path = stripLocationSuffix(path);
  if (path.isEmpty) return null;

  final lower = path.toLowerCase();
  final readable = kReadableExtensions.any(lower.endsWith);

  // 3) 绝对路径：POSIX `/…`、Windows `C:\…` / `C:/…`、UNC `\\…`。
  //    只要看起来有扩展名，或者本来就是绝对路径，都算。
  if (isAbsoluteWorkspacePath(path)) {
    return readable || path.contains('.') ? toWirePath(path) : null;
  }

  // 4) 相对路径：必须有明确扩展名，且有 cwd 才能拼。
  if (!readable) return null;
  final base = cwd?.trim();
  if (base == null || base.isEmpty) return null;
  return joinWorkspacePath(base, path);
}

/// 打开工作区文件（全屏查看）。返回 true 表示这次点击已被本模块消化。
Future<bool> openWorkspacePath(
  BuildContext context,
  ChatState state,
  String raw, {
  required DsColors colors,
}) async {
  final current = state.sessions.where((s) => s.id == state.sessionId);
  final cwd = current.isEmpty ? null : current.first.cwdAbsolute;

  // 图片链接（`[截图](app/build/shots/x.png)`）先走全屏查看器：这类路径的
  // 扩展名不在 kReadableExtensions 里，落到下面会当「不是文件」丢给浏览器，
  // 手机上没有能打开它的程序 —— 点了等于没反应（2026-12-03 真机反馈）。
  final imagePath = workspaceImagePathOf(raw, cwd: cwd);
  if (imagePath != null) {
    try {
      final bytes = await loadWorkspaceImageBytes(state, imagePath);
      if (!context.mounted) return true;
      await openImageViewer(context, bytes: bytes);
    } on Exception {
      if (!context.mounted) return true;
      _toastImageFailure(context, raw);
    }
    return true;
  }

  final path = workspacePathOf(raw, cwd: cwd);
  if (path == null) return false;
  if (!context.mounted) return true;

  final name = path.split('/').where((s) => s.isNotEmpty).lastOrNull ?? path;
  final loc = locationOf(raw);
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => MdViewerPage(
        gateway: state.gateway,
        absolutePath: path,
        title: name,
        colors: colors,
        startLine: loc?.start,
        endLine: loc?.end,
      ),
    ),
  );
  return true;
}

/// 当前会话的工作目录（绝对路径）；拿不到就 null。
///
/// 正文里的相对图片/文件路径都按它拼（与 [openWorkspacePath] 同一口径）。
String? sessionCwdOf(ChatState state) {
  final id = state.sessionId;
  if (id == null || id.isEmpty) return null;
  for (final s in state.sessions) {
    if (s.id != id) continue;
    final cwd = s.cwdAbsolute;
    return (cwd == null || cwd.isEmpty) ? null : cwd;
  }
  return null;
}

/// 正文图片的取字节器：绝对路径 → `root-resolve` 帧 → `roots/{id}/content`。
///
/// 真机反馈 2026-12-03：`![](app/build/shots/x.png)` 这类工作区图片在手机上
/// 原本是灰底裂图（手机看不到宿主机的文件）。桥本来就有这两条只读端点
/// （Bearer 鉴权、限定授权根），只是渲染层从没走过 —— 这里补上。
Future<Uint8List> loadWorkspaceImageBytes(
  ChatState state,
  String absolutePath,
) async {
  // 磁盘缓存 + 内存 LRU + 4 路并发 + 429 冷却都在 asset_cache.dart：
  // 长会话里同一张图划回去不再重走两次桥。
  return loadWorkspaceImageBytesCached(state.gateway, absolutePath);
}

/// 图片取不到时的提示：手机端只弹一条，不打断阅读。
void _toastImageFailure(BuildContext context, String raw) {
  final name = raw.split('/').where((s) => s.isNotEmpty).lastOrNull ?? raw;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(L10n.tr('ui-misc.s31', {'name': name}))),
  );
}
