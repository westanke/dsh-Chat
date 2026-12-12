/// 助手回复里的媒体块（桥 `media-blocks-v1`，2026-12-08 起消费）。
///
/// ## 形状（桥 v2.24.0 起投影；`ADR-0012` / `src/host/chat/assistant-media.ts`）
///
/// 桥把 `assistant/message` 文本里**绝对路径 + 媒体扩展名**（视频/音频/svg）摘出来，
/// 追加块；不读盘，所以「存在吗、多大」只有取字节那一步才知道。老桥没有这个块时，
/// 客户端按「content 数组里的附加块」容错，不认识的 type 按原逻辑忽略。
///
/// assistant/message 的 content 数组里会多出一种块：
/// `{type:'media', mediaType:'image/png', path:'D:/x/frame1s.png', name:'frame1s.png'}`。
/// 桥把助手**正文里提到的绝对路径**投影成块，历史与实时同源（本客户端的
/// committed 路径统一 reloadHistory，所以只走历史这一条）。
///
/// ## 三个必须知道的性质
///
/// 1. **块里没有字节**，`path` 只是提示：桥侧投影不碰文件系统（真机 2026-12-08
///    实测：当前桥对助手回复里的 .mp4 路径**不投影**，所以视频块暂时只会出现在
///    升级后的桥上；块解析本身按上表做，不依赖文件存在），所以
///    「存在吗、多大、能不能读」只有取字节那一步才知道 → 两步走
///    （`/roots/resolve` → `/roots/{rootId}/content`）。
/// 2. **块不是授权**：路径在授权根外时块照样出现，取字节回 `FILE_404`，
///    界面按错误文案显示原因。
/// 3. **未知 mediaType 别当错误**：按 [ContentMediaRef.isImage] 分类，
///    非图片一律降级成「文件行」，不崩不空。
library;

import '../design/l10n.dart';

/// 一条媒体块。
class ContentMediaRef {
  const ContentMediaRef({
    required this.mediaType,
    required this.path,
    required this.name,
  });

  /// MIME，如 `image/png` / `video/mp4` / `audio/mpeg`（桥按扩展名查表）。
  final String mediaType;

  /// 服务器绝对路径，正斜杠（与 deliverables 同口径）。
  final String path;

  /// 文件名（已去掉目录）。
  final String name;

  factory ContentMediaRef.from(Map<String, dynamic> block) {
    final path = _string(block['path']);
    final rawName = _string(block['name']);
    // 文件名可能缺、可能只有 Windows 反斜杠路径：先定 name，再按它补 MIME
    // （否则 `{path:'D:/x/a.wav'}` 会得到 octet-stream，视频/音频全降级成文件）。
    final name = rawName.isEmpty ? baseNameOf(path) : rawName;
    final mediaType = _string(block['mediaType']);
    return ContentMediaRef(
      mediaType: mediaType.isEmpty ? mediaTypeForName(name) : mediaType,
      path: path,
      name: name,
    );
  }

  /// 只有 path 是硬条件：没路径就点不开，也就不该上屏。
  bool get isValid => path.isNotEmpty;

  bool get isImage => mediaType.startsWith('image/');
  bool get isVideo => mediaType.startsWith('video/');
  bool get isAudio => mediaType.startsWith('audio/');

  /// 中文类型标签（界面上不显示裸 MIME）。
  String get kindLabel {
    if (isImage) return L10n.tr('bridge-core.s130');
    if (isVideo) return L10n.tr('bridge-core.s131');
    if (isAudio) return L10n.tr('bridge-core.s132');
    return L10n.tr('bridge-core.s133');
  }

  Map<String, dynamic> toJson() => {
    'type': 'media',
    'mediaType': mediaType,
    'path': path,
    'name': name,
  };

  @override
  bool operator ==(Object other) =>
      other is ContentMediaRef &&
      other.mediaType == mediaType &&
      other.path == path &&
      other.name == name;

  @override
  int get hashCode => Object.hash(mediaType, path, name);
}

String _string(Object? v) => v is String ? v : '';

/// 路径比较口径：统一正斜杠（Windows 的 `D:\a` 与 wire 里的 `D:/a` 同一路径）。
String normalizeMediaPath(String path) => path.replaceAll('\\', '/');

/// 扩展名 → MIME 的兜底表（只在块里 mediaType 缺失时用；正常情况桥会给）。
const Map<String, String> _mimeByExtension = {
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'bmp': 'image/bmp',
  'avif': 'image/avif',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'svg': 'image/svg+xml',
  'mp4': 'video/mp4',
  'm4v': 'video/mp4',
  'mov': 'video/quicktime',
  'webm': 'video/webm',
  'mkv': 'video/x-matroska',
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'aac': 'audio/aac',
  'wav': 'audio/wav',
  'flac': 'audio/flac',
  'ogg': 'audio/ogg',
  'opus': 'audio/opus',
};

/// 按文件名猜 MIME（取不到就 `application/octet-stream`）。
String mediaTypeForName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return 'application/octet-stream';
  final ext = name.substring(dot + 1).toLowerCase();
  return _mimeByExtension[ext] ?? 'application/octet-stream';
}

/// 从路径取文件名（正/反斜杠都认；Windows 主机历史数据里可能留反斜杠）。
String baseNameOf(String path) {
  final normalized = path.replaceAll(r'\', '/');
  final slash = normalized.lastIndexOf('/');
  return slash < 0 ? normalized : normalized.substring(slash + 1);
}

/// 从 content 数组里挑出媒体块（幂等、去重、最多 [maxMediaPerMessage] 条）。
/// content 是 primitive 字符串时直接返回空表。
List<ContentMediaRef> mediaRefsOf(dynamic content) {
  if (content is! List) return const [];
  final out = <ContentMediaRef>[];
  final seen = <String>{};
  for (final block in content) {
    if (block is! Map) continue;
    if (block['type'] != 'media') continue;
    final ref = ContentMediaRef.from(Map<String, dynamic>.from(block));
    if (!ref.isValid) continue;
    if (!seen.add(ref.path)) continue;
    out.add(ref);
    if (out.length >= maxMediaPerMessage) break;
  }
  return out;
}

/// 单条消息最多渲染几条媒体块（与桥 `MEDIA_BLOCK_MAX_PER_MESSAGE` 同值）。
const int maxMediaPerMessage = 8;

/// 正文「裸媒体路径」降级显示的上限（桥没投影媒体块时，视频/音频只留 3 条）。
const int maxMediaFromText = 3;

/// 路径 token：从 `/` 起，到空白或常见中英文标点为止。
/// 前面不能是路径字符（`./x.mp4`、`out/x.mp4` 里的斜杠都不算绝对路径起点）。
final RegExp _pathToken = RegExp(
  r'(?<![A-Za-z0-9._~-])/[^\s`"<>()\[\]{}（），。；：！？【】]+',
);

/// 从助手正文里认出**绝对路径形式的视频/音频文件**。
///
/// 桥把媒体投影成 `type:'media'` 块之前，助手回复里的 `../out.mp4` 只是一段
/// 纯文本；客户端按「以 `/` 开头 + 扩展名是已知视频/音频」做**降级**识别，
/// 让真机至少能点开播。图片不在其列（图片有自己的 image 块/handoff 通道）。
///
/// 误判兜底在 UI 侧：`DsInlineMediaFromText` 会先 `roots/resolve`，解析不到
/// 的文件直接不显示，正文一个字不改。
List<ContentMediaRef> mediaRefsFromText(String text) {
  if (text.isEmpty) return const [];
  final out = <ContentMediaRef>[];
  final seen = <String>{};
  for (final match in _pathToken.allMatches(text)) {
    var path = match.group(0)!;
    // 句末标点（英文逗号/句号/分号）不算路径。
    while (path.isNotEmpty && '.,;:!?'.contains(path[path.length - 1])) {
      path = path.substring(0, path.length - 1);
    }
    if (path.length < 2) continue;
    final mediaType = mediaTypeForName(baseNameOf(path));
    if (!mediaType.startsWith('video/') && !mediaType.startsWith('audio/')) {
      continue;
    }
    if (!seen.add(path)) continue;
    out.add(
      ContentMediaRef(mediaType: mediaType, path: path, name: baseNameOf(path)),
    );
    if (out.length >= maxMediaFromText) break;
  }
  return out;
}
