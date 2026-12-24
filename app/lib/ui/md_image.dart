/// 正文里的图片（真机反馈 2026-12-03）：`![](app/build/shots/x.png)` 这类
/// **工作区本地路径**在手机上原本是灰底裂图 —— 手机读的是自己的存储，宿主机
/// 工作区里的文件它看不见，桥也没有把这些文件变成可 GET 的 URL。
///
/// 这里把图片分三路：
/// - `http(s)://` → 网络图（官方口径，失败给文件卡而不是裂图）；
/// - `data:` → 内联字节直接解；
/// - 工作区路径（绝对 / `file://` / 相对会话 cwd）→ 走网关
///   `GET /api/v1/roots/{rootId}/content` 取字节（Bearer 鉴权，与历史图片同一条路）；
///   拿不到就退化成一枚**文件卡**（图标 + 文件名 + 可点重试），不再出现裂图。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../bridge/gateway_events.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'image_viewer.dart';

/// 当作图片打开的扩展名。**必须**是图片：正文里 `.dart`、`.md` 这类路径
/// 由 `workspace_link.dart` 走全屏查看页，不该在这里抢。
const List<String> kImageExtensions = [
  '.png',
  '.jpg',
  '.jpeg',
  '.webp',
  '.gif',
  '.bmp',
  '.heic',
];

/// 取工作区图片字节（入参是绝对路径）。由调用方注入，便于测试替换。
typedef WorkspaceImageBytes = Future<Uint8List> Function(String absolutePath);

/// 一条路径是不是「已经绝对」：POSIX 的 `/…`、Windows 盘符的 `C:\…` / `C:/…`、
/// UNC 的 `\\server\…`。
///
/// 为什么自成一条判据（2026-12-02 真机）：Windows 宿主上助手写的是
/// `D:\Programs\Toonflow-app\data\.tmp\out\cmp3.png`，早先只认 `startsWith('/')`，
/// 于是这条被当成**相对路径**拼到会话 cwd 后面 —— 拼出一个不存在的路径，
/// `/roots/resolve` 回 404，界面报「不在授权目录内」，看着像权限问题。
bool isAbsoluteWorkspacePath(String path) {
  if (path.startsWith('/')) return true;
  if (RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path)) return true;
  return path.startsWith(r'\\');
}

/// 送桥前统一成**正斜杠**。桥的 `wireRelative` 也用 `/`，两端保持一致，
/// 免得同一个文件在「原路径」与「相对路径」两种写法下被当成两个。
String toWirePath(String path) => path.replaceAll(r'\', '/');

/// 相对路径拼到会话 cwd 后面（两侧都先归一到正斜杠）。
String joinWorkspacePath(String? cwd, String relative) {
  final base = toWirePath(cwd ?? '').replaceAll(RegExp(r'/+$'), '');
  return '$base/${toWirePath(relative)}';
}

/// 把 Markdown 图片地址解析成「可读的工作区绝对路径」；不是本地图片就返回 null。
///
/// 判据与 [workspacePathOf] 一致（scheme → file:// → 绝对 → 相对 cwd），
/// 但**只认图片扩展名**：`![](docs/plan.md)` 不该被当图渲染。
String? workspaceImagePathOf(String raw, {String? cwd}) {
  final text = raw.trim();
  if (text.isEmpty) return null;

  final scheme = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*)://').firstMatch(text);
  String path = text;
  if (scheme != null) {
    final name = scheme.group(1)!.toLowerCase();
    // 网络图与 data: 由 md_image 的另一条分支处理。
    if (name != 'file') return null;
    path = Uri.tryParse(text)?.toFilePath() ?? text.substring(7);
  }
  if (path.contains('://')) return null;

  // Markdown 里常把路径写在句子里，行尾标点要剔掉（与 workspacePathOf 同口径，
  // 另外补上中文全角句读 —— 正文是中文时 `x.png）。` 这种尾巴很常见）。
  path = path.replaceAll(
    RegExp(
      r'[.,;:)\]}'
      "'"
      r'。，、；：）】」』！？]+$',
    ),
    '',
  );
  if (path.isEmpty) return null;
  if (!kImageExtensions.any(path.toLowerCase().endsWith)) return null;

  // Windows 盘符 / UNC 也算绝对（`D:\…` 早先被当成相对路径拼到 cwd 后面）。
  if (isAbsoluteWorkspacePath(path)) return toWirePath(path);

  final base = cwd?.trim();
  if (base == null || base.isEmpty) return null;
  return joinWorkspacePath(base, path);
}

/// 正文图片：网络图、内联图、工作区图三合一，外加统一的降级卡片。
class DsMarkdownImage extends StatefulWidget {
  const DsMarkdownImage({
    super.key,
    required this.url,
    required this.colors,
    this.width,
    this.height,
    this.cwd,
    this.cwdOf,
    this.loadBytes,
    this.maxWidth = 320,
  });

  final String url;
  final DsColors colors;

  /// Markdown 的 `![WxH](...)` 里声明的尺寸（可空）。
  final double? width;
  final double? height;

  /// 会话工作目录：相对路径按它拼绝对路径。
  final String? cwd;

  /// 取 cwd 的**实时**回调（优先于 [cwd]）。
  ///
  /// 不能用构造时传进来的静态 cwd：`GptMarkdown` 只在正文文本变化时重建
  /// span，新会话第一帧拿不到 cwd 时，之后 `sessions` 填好了它也不会重调
  /// `imageBuilder`（2026-12-03 鸿蒙真机实测：卡片永远停在「待定位工作目录」）。
  final String? Function()? cwdOf;

  final WorkspaceImageBytes? loadBytes;
  final double maxWidth;

  @override
  State<DsMarkdownImage> createState() => _DsMarkdownImageState();
}

class _DsMarkdownImageState extends State<DsMarkdownImage> {
  /// 进程内缓存（工作区文件在一次会话里基本不变；按绝对路径存）。
  static final Map<String, Uint8List> _cache = {};

  String? _path;
  Uint8List? _bytes;
  String? _error;
  bool _loading = false;

  bool get _isNetwork =>
      RegExp(r'^https?://', caseSensitive: false).hasMatch(widget.url.trim());

  bool get _isData => widget.url.trimLeft().toLowerCase().startsWith('data:');

  /// cwd 还没到时的补加载定时器（拿到 cwd 或重试用尽就停）。
  Timer? _cwdRetry;
  int _cwdTries = 0;

  String? get _cwd => widget.cwdOf?.call() ?? widget.cwd;

  @override
  void initState() {
    super.initState();
    _path = workspaceImagePathOf(widget.url, cwd: _cwd);
    if (_isData) {
      _bytes = _decodeDataUrl(widget.url);
    } else if (!_isNetwork && _path != null) {
      final cached = _cache[_path!];
      if (cached != null) {
        _bytes = cached;
      } else {
        unawaited(_load());
      }
    }
    if (!_isNetwork && !_isData && _path == null) _scheduleCwdRetry();
  }

  /// cwd 迟到时的补加载：1s 一次、最多 6 次（会话列表通常在首帧后 1s 内到）。
  void _scheduleCwdRetry() {
    if (widget.cwdOf == null) return;
    _cwdRetry?.cancel();
    _cwdRetry = Timer(const Duration(seconds: 1), () {
      if (!mounted || _cwdTries >= 6) return;
      _cwdTries++;
      final path = workspaceImagePathOf(widget.url, cwd: _cwd);
      if (path == null) {
        _scheduleCwdRetry();
        return;
      }
      setState(() => _path = path);
      unawaited(_load());
    });
  }

  @override
  void dispose() {
    _cwdRetry?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant DsMarkdownImage old) {
    super.didUpdateWidget(old);
    // cwd 也要比：新会话刚进来时 `sessions` 还没把 cwd 填好，第一次渲染
    // 拿不到路径；等会话列表刷新后 cwd 补上，这里必须重新算一遍并加载，
    // 否则那张图会永远停在「无法预览」。
    if (old.url != widget.url || old.cwd != widget.cwd) {
      _bytes = null;
      _error = null;
      _path = workspaceImagePathOf(widget.url, cwd: _cwd);
      final cached = _path == null ? null : _cache[_path!];
      if (cached != null) {
        _bytes = cached;
      } else if (!_isNetwork && !_isData && _path != null) {
        unawaited(_load());
      }
    }
  }

  Future<void> _load() async {
    _path ??= workspaceImagePathOf(widget.url, cwd: _cwd);
    final path = _path;
    final loader = widget.loadBytes;
    if (path == null || loader == null || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final bytes = await loader(path);
      _cache[path] = bytes;
      if (!mounted) return;
      setState(() {
        _bytes = bytes;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      // 桥的文件 404（不存在 / 超出工作区根 / 兜底）只给卡片，其余是网络问题；
      // 正文里一张图取不到不该打断阅读。
      final message = e is RequestException &&
              const <String>{
                'FILE_404',
                'FILE_NOT_FOUND',
                'FILE_OUTSIDE_ROOTS',
              }.contains(e.code)
          ? L10n.tr('chatrender.s72')
          : L10n.tr('chatrender.s73');
      setState(() {
        _error = message;
        _loading = false;
      });
    }
  }

  static Uint8List? _decodeDataUrl(String url) {
    final comma = url.indexOf(',');
    if (comma < 0) return null;
    final meta = url.substring(0, comma);
    if (!meta.toLowerCase().contains('base64')) return null;
    try {
      return base64Decode(url.substring(comma + 1));
    } on FormatException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    final w = widget.width;
    final h = widget.height;

    final bytes = _bytes;
    if (bytes != null) {
      // 点图放大（与历史图片同口径：黑底 + 双指缩放）。
      return GestureDetector(
        onTap: () => unawaited(openImageViewer(context, bytes: bytes)),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.memory(
            bytes,
            width: w,
            height: h,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) =>
                _fallback(colors, L10n.tr('chatrender.s74')),
          ),
        ),
      );
    }
    if (_isNetwork) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.network(
          widget.url.trim(),
          width: w,
          height: h,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) =>
              _fallback(colors, L10n.tr('chatrender.s75')),
          loadingBuilder: (ctx, child, progress) => progress == null
              ? child
              : _placeholder(colors, L10n.tr('chatrender.s76')),
        ),
      );
    }

    final pending = _path == null && !_isNetwork && !_isData;
    final label =
        _error ??
        (_loading
            ? L10n.tr('chatrender.s77')
            : (pending
                  ? L10n.tr('chatrender.s78')
                  : L10n.tr('chatrender.s79')));
    // 路径未知也能点：多半是会话工作目录还没到，点一下重算再取。
    final canRetry =
        widget.loadBytes != null &&
        (_error != null || pending) &&
        (_path != null ||
            workspaceImagePathOf(widget.url, cwd: widget.cwd) != null);
    final card = _fallback(
      colors,
      label,
      name: _basename(_path ?? widget.url),
      onTap: canRetry ? _load : null,
    );
    // 本地图给个外框，视觉上跟正文分段（官方附件卡是浅灰底 + 圆角）。
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.maxWidth),
      child: card,
    );
  }

  Widget _placeholder(DsColors colors, String text) => Container(
    width: 120,
    height: 60,
    alignment: Alignment.center,
    color: colors.bgLayer2,
    child: Text(
      text,
      style: DsTypography.small.copyWith(color: colors.labelTertiary),
    ),
  );

  Widget _fallback(
    DsColors colors,
    String text, {
    String? name,
    VoidCallback? onTap,
  }) {
    final body = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.bgLayer2,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.borderL1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.image_outlined, size: 18, color: colors.labelTertiary),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name ?? text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.small.copyWith(
                    color: colors.labelPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  text,
                  style: DsTypography.small.copyWith(
                    color: colors.labelTertiary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return body;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: body,
    );
  }
}

String _basename(String path) {
  final parts = path.split('/').where((s) => s.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}
