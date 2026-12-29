import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'dlog.dart';
import 'gateway.dart';
import 'image_load_limiter.dart';
import '../design/l10n.dart';

/// 正文图片的磁盘缓存（对照 asulada/dsh-chat 的 `bridge/asset_cache.dart`）。
///
/// 为什么要有它：手机看一次图要走两次桥（`root-resolve` 帧 +
/// `roots/{id}/content`），长会话里同一张图划走再划回来、每次重进会话
/// 都重下；桥还有「每对端 120 次/分钟」的限流，连投几十张图会直接 429。
///
/// 落盘格式：`<sha1(绝对路径)>.bin`，第一行是 JSON 头
/// `{"p":绝对路径,"e":弱 ETag,"t":新鲜截止毫秒,"s":字节数}`，换行后是原始字节。
/// 头里同时带 path 与 etag，扫描目录时不用文件名反推、校验也不用再打桥。
///
/// 新鲜度（与参考实现一致）：
/// - `freshFor`（默认 10 分钟）内：直接读盘，不问桥；
/// - 过期：重走 `root-resolve` 帧拿 `size/modifiedAt` 组弱 ETag，若与头里
///   etag 一致（宿主文件没动），用磁盘字节并刷新鲜期；否则重下；
/// - 本地命中（同尺寸同 mtime）也顺手刷新鲜期 —— 桥的 ETag 与参考实现
///   `weakEtagOf` 同算法，这里直接复用。
///
/// 容量：总量 [maxBytes]（默认 48 MiB）按最近使用淘汰；单张超过
/// [maxEntryBytes]（默认 16 MiB）不落盘，免得一张巨图把整库挤空。
class AssetCache {
  AssetCache({
    required this.dir,
    this.maxBytes = 48 << 20,
    this.maxEntryBytes = 16 << 20,
    this.freshFor = const Duration(minutes: 10),
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  /// 目录缓存：`.../files/asset_cache`；`filesDir` 拿不到（iOS/鸿蒙首帧前）
  /// 返回 null，此时不落盘、只走内存缓存。
  static AssetCache? instance;

  /// 总开关（设置页「缓存正文图片」）。关掉后现存的盘上字节仍占空间，
  /// 但不再读写 —— 要腾空间点「清理图片缓存」。
  static bool enabled = true;

  final Directory dir;
  final int maxBytes;
  final int maxEntryBytes;
  final Duration freshFor;
  final DateTime Function() _now;

  /// 已登记条目的磁盘占用、最近使用时间（内存态，扫描后重建）。
  final Map<String, int> _bytes = {};
  final Map<String, DateTime> _usedAt = {};

  bool _scanned = false;
  int _usage = 0;

  /// 路径 → 缓存文件；缓存关闭或没有文件目录时返回 null。
  static AssetCache? resolveDir({String? filesDir}) {
    if (filesDir == null || filesDir.isEmpty) return null;
    final dir = Directory('$filesDir/asset_cache');
    return AssetCache(dir: dir);
  }

  /// 启动时调用一次（main.dart），之后 [instance] 全局可用。
  static AssetCache? init({String? filesDir}) {
    final cache = resolveDir(filesDir: filesDir);
    instance = cache;
    return cache;
  }

  /// 当前是否真的在用磁盘缓存。
  static bool get active => enabled && instance != null;

  // ---- 读写 ----

  /// 取一张工作区图片的字节：内存 → 新鲜盘 → ETag 校验 → 重下。
  ///
  /// 限流/并发/失败冷却在 [loadWorkspaceImageBytesCached]，这里只管字节来源。
  Future<Uint8List> loadImage(GatewayClient gateway, String absolutePath) {
    return _loadImage(gateway, _normKey(absolutePath));
  }

  Future<Uint8List> _loadImage(GatewayClient gateway, String key) async {
    _ensureScanned();
    final hit = _readFresh(key);
    if (hit != null) return hit;

    final resolved = await gatewayResolvePath(gateway, key);
    final etag = weakEtagOf(resolved);
    final stale = _readEntry(key);
    if (stale != null &&
        stale.etag == etag &&
        stale.bytes.length == resolved.size) {
      // 宿主文件没变：盘上就是最新的，刷新鲜期即可。
      _touch(key);
      await _rewriteHeader(key, etag, stale.bytes.length);
      return stale.bytes;
    }

    final bytes = Uint8List.fromList(
      await gatewayReadFileBytes(gateway, resolved.rootId, resolved.path),
    );
    await store(key, bytes, etag: etag);
    return bytes;
  }

  /// 不可变内容（聊天附件 sha256 / image-handoff）取字节：
  /// 内容寻址、永不改，命中过就一直用，不再校验、不再打桥。
  Future<Uint8List> loadImmutable(
    String key,
    Future<Uint8List> Function() fetch,
  ) async {
    if (!enabled) return fetch();
    _ensureScanned();
    final entry = _readEntry(key);
    if (entry != null) {
      _touch(key);
      return entry.bytes;
    }
    final bytes = await fetch();
    await store(key, bytes, immutable: true);
    return bytes;
  }

  /// 落盘（超过单张上限、缓存目录不可写时静默跳过）。
  Future<void> store(
    String key,
    Uint8List bytes, {
    String? etag,
    bool immutable = false,
  }) async {
    if (bytes.length > maxEntryBytes) return;
    _ensureScanned();
    try {
      await dir.create(recursive: true);
      final target = _entryPath(key);
      final tmp = File('${target.path}.tmp');
      final header = jsonEncode({
        'p': key,
        'e': etag ?? '',
        // 不可变内容给一个「永久新鲜」截止（约 292 年），省一次桥校验。
        't': immutable
            ? _now().add(const Duration(days: 106751)).millisecondsSinceEpoch
            : _now().add(freshFor).millisecondsSinceEpoch,
        's': bytes.length,
      });
      final sink = tmp.openWrite();
      sink.add(utf8.encode('$header\n'));
      sink.add(bytes);
      await sink.flush();
      await sink.close();
      await tmp.rename(target.path);
      final old = _bytes[key];
      if (old != null) _usage -= old;
      _bytes[key] = bytes.length;
      _usedAt[key] = _now();
      _usage += bytes.length;
      await _evictIfNeeded();
    } on FileSystemException catch (e) {
      // 存储满/无权限：缓存是锦上添花，正文照常显示。
      DshLog.w('asset cache store failed: $e');
    }
  }

  /// 直接读一份新鲜条目（不做网络校验）；没有/已过期返回 null。
  /// 给测试与「本地命中」判据用。
  Uint8List? cachedBytes(String key) => _readFresh(key);

  /// 缓存总占用（字节）。
  int get usageBytes {
    _ensureScanned();
    return _usage;
  }

  /// 条目数（测试断言用）。
  int get entryCount {
    _ensureScanned();
    return _bytes.length;
  }

  /// 「12.3 MB / 48 MB」——设置页展示用。
  String usageLabel() =>
      '${formatBytes(usageBytes)} / ${formatBytes(maxBytes)}';

  /// 清空：删掉全部缓存文件，占用归零。
  Future<int> clear() async {
    _ensureScanned();
    final removed = _usage;
    for (final key in _bytes.keys.toList()) {
      await _deleteQuietly(_entryPath(key));
    }
    _bytes.clear();
    _usedAt.clear();
    _usage = 0;
    if (await dir.exists()) {
      try {
        await for (final e in dir.list()) {
          if (e is File) await _deleteQuietly(e);
        }
      } on FileSystemException {
        // 目录正被别的线程清：忽略。
      }
    }
    return removed;
  }

  void _touch(String key) => _usedAt[key] = _now();

  Future<void> _evictIfNeeded() async {
    while (_usage > maxBytes && _bytes.isNotEmpty) {
      String? oldestKey;
      DateTime? oldest;
      for (final key in _bytes.keys) {
        final used = _usedAt[key];
        if (used == null) {
          oldestKey = key;
          break;
        }
        if (oldest == null || used.isBefore(oldest)) {
          oldest = used;
          oldestKey = key;
        }
      }
      final key = oldestKey;
      if (key == null) break;
      await _deleteQuietly(_entryPath(key));
      _usage -= _bytes.remove(key) ?? 0;
      _usedAt.remove(key);
    }
  }

  // ---- 盘上格式 ----

  File _entryPath(String key) {
    final name = sha1.convert(utf8.encode(key)).toString();
    return File('${dir.path}/$name.bin');
  }

  Uint8List? _readFresh(String key) {
    final entry = _readEntry(key);
    if (entry == null) return null;
    if (_now().millisecondsSinceEpoch <= entry.freshUntil) {
      _touch(key);
      return entry.bytes;
    }
    return null;
  }

  _CacheEntry? _readEntry(String key) {
    _ensureScanned();
    final file = _entryPath(key);
    try {
      if (!file.existsSync()) return null;
      final raf = file.openSync();
      try {
        final head = _readLine(raf);
        if (head == null) {
          _dropBroken(key, file);
          return null;
        }
        final j = jsonDecode(head);
        if (j is! Map) {
          _dropBroken(key, file);
          return null;
        }
        final size = (j['s'] as num?)?.toInt() ?? 0;
        // 头行的 \n 也要跳过；readSync 从 0 开始，所以偏移 = 头长 + 1。
        final bytes = Uint8List(size);
        raf.setPositionSync(utf8.encode(head).length + 1);
        var read = 0;
        while (read < size) {
          final n = raf.readIntoSync(bytes, read, read + size);
          if (n <= 0) break;
          read += n;
        }
        if (read != size) {
          _dropBroken(key, file);
          return null;
        }
        return _CacheEntry(
          bytes: bytes,
          etag: (j['e'] as String?) ?? '',
          freshUntil: (j['t'] as num?)?.toInt() ?? 0,
        );
      } finally {
        raf.closeSync();
      }
    } on FileSystemException {
      return null;
    } on FormatException {
      _dropBroken(key, file);
      return null;
    }
  }

  /// 重写头（只改 t 字段），不重写字节。
  Future<void> _rewriteHeader(String key, String etag, int size) async {
    // 简单可靠的做法：读旧字节 → 覆盖写（单图 ≤16 MiB，只在过期校验时发生）。
    final entry = _readEntry(key);
    if (entry == null) return;
    await store(key, entry.bytes, etag: etag);
  }

  void _dropBroken(String key, File file) {
    _deleteQuietly(file);
    _usage -= _bytes.remove(key) ?? 0;
    _usedAt.remove(key);
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (file.existsSync()) await file.delete();
    } on FileSystemException {
      // 已被别处删掉：忽略。
    }
  }

  /// 读第一行（JSON 头）；找不到换行或超长返回 null。
  static String? _readLine(RandomAccessFile raf) {
    final buf = <int>[];
    final one = [0];
    while (true) {
      final n = raf.readIntoSync(one, 0, 1);
      if (n <= 0) return null;
      if (one[0] == 10) break; // \n
      buf.add(one[0]);
      if (buf.length > 4096) return null;
    }
    try {
      return utf8.decode(buf);
    } on FormatException {
      return null;
    }
  }

  /// 首次访问时扫一遍目录：登记占用、删掉 `.tmp` 与坏条目。
  void _ensureScanned() {
    if (_scanned) return;
    _scanned = true;
    try {
      if (!dir.existsSync()) return;
      for (final e in dir.listSync()) {
        if (e is! File) continue;
        final name = e.path.split(Platform.pathSeparator).last;
        if (name.endsWith('.tmp')) {
          _deleteQuietly(e);
          continue;
        }
        try {
          final raf = e.openSync();
          String? head;
          try {
            head = _readLine(raf);
          } finally {
            raf.closeSync();
          }
          if (head == null) {
            _deleteQuietly(e);
            continue;
          }
          final j = jsonDecode(head) as Map<String, dynamic>;
          final key = (j['p'] as String?) ?? '';
          final size = (j['s'] as num?)?.toInt() ?? 0;
          if (key.isEmpty || size <= 0) {
            _deleteQuietly(e);
            continue;
          }
          _bytes[key] = size;
          _usedAt[key] = e.lastModifiedSync();
          _usage += size;
        } on Object {
          _deleteQuietly(e);
        }
      }
    } on FileSystemException {
      // 目录不可读：就当空缓存。
    }
  }
}

/// 弱 ETag：`W/"<size base36>-<mtime 毫秒 base36>"`。
///
/// 与桥 `src/host/file-service.ts` 的 `etagFromStat` 同算法（见 goal 记录：
/// `Math.trunc(size)` / `Math.floor(mtimeMs)`），所以本地比对等价于向桥问一次。
String weakEtagOf(ResolvedFile f) {
  final size = (f.size ?? 0).toRadixString(36);
  final mtime = (f.modifiedAt ?? 0).toRadixString(36);
  return 'W/"$size-$mtime"';
}

/// 人读字节数：`0 B` / `512 B` / `1.5 KB` / `12.3 MB`。
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) {
    return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  }
  final mb = kb / 1024;
  if (mb < 1024) {
    return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  }
  return '${(mb / 1024).toStringAsFixed(1)} GB';
}

/// 规范路径：Windows 反斜杠统一成 `/`，去掉尾部斜杠（缓存键与 resolve 同一口径）。
String _normKey(String path) {
  var p = path.replaceAll(r'\', '/');
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

class _CacheEntry {
  const _CacheEntry({
    required this.bytes,
    required this.etag,
    required this.freshUntil,
  });

  final Uint8List bytes;
  final String etag;
  final int freshUntil;
}

// ---- 内存缓存 + 并发/限流护栏 ----

/// 内存里最近取到的图片字节（上限 48 MiB，与磁盘缓存同一预算的一半，
/// 进程活着的这段时间划回去是零等待）。
final LruByteCache _imageMemCache = LruByteCache(maxBytes: 48 << 20);

/// 同时最多 4 张在取（FIFO）。
final ImageLoadLimiter _imageLimiter = ImageLoadLimiter(maxConcurrent: 4);

/// 429 之后的 10 秒冷却（对同一路径）。
final FailureCooldown _imageCooldown = FailureCooldown();

/// 正文图片的统一取字节器：内存 → 磁盘（新鲜/ETag）→ 桥，外加
/// 并发上限与 429 退避。`workspace_link.dart` 的 `loadWorkspaceImageBytes`
/// 委托到这里，测试可以直接调（`enabled=false` 时退化成分层直取）。
Future<Uint8List> loadWorkspaceImageBytesCached(
  GatewayClient gateway,
  String absolutePath,
) async {
  final key = _normKey(absolutePath);
  final hit = _imageMemCache.get(key);
  if (hit != null) return hit;
  if (_imageCooldown.blocked(key)) {
    throw RequestException('RATE_LIMITED', L10n.tr('bridge-net.s74'));
  }
  try {
    final bytes = await _imageLimiter.run(() async {
      final cache = AssetCache.instance;
      final raw = (AssetCache.active && cache != null)
          ? await cache.loadImage(gateway, key)
          : await _directFetch(gateway, key);
      return raw;
    });
    _imageMemCache.put(key, bytes);
    return bytes;
  } on RequestException catch (e) {
    if (_isRateLimited(e)) _imageCooldown.record(key);
    rethrow;
  }
}

Future<Uint8List> _directFetch(GatewayClient gateway, String path) async {
  final resolved = await gatewayResolvePath(gateway, path);
  final bytes = await gatewayReadFileBytes(
    gateway,
    resolved.rootId,
    resolved.path,
  );
  return Uint8List.fromList(bytes);
}

bool _isRateLimited(RequestException e) =>
    e.code == 'RATE_LIMITED' ||
    e.code == 'HTTP_429' ||
    e.message.contains('429');

/// 清空图片内存缓存（设置页「清理图片缓存」连带调用；磁盘由 [AssetCache.clear]）。
void clearImageMemoryCache() => _imageMemCache.clear();
