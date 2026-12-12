/// 文件日志：vivo logcat 会滤掉 flutter/debugPrint，关键链路事件写进
/// app 私有文件（debug 包可用 `adb shell run-as com.dsh.dshchat cat` 读取）。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';

class DshLog {
  DshLog._();

  static File? _file;

  /// 设置页「诊断日志」开关：关闭后只跳过写入，保留文件已有内容。
  /// 默认 true（保持加开关之前的行为，与 companion AppPreferences 默认一致）。
  static bool enabled = true;

  /// 日志文件名（三端一致）。
  static const String fileName = 'dsh.log';

  /// 日志所在目录：Android 走 app 私有 files 目录（debug 包 `run-as` 可读）；
  /// 其它平台（iOS / 鸿蒙）拿不到沙盒绝对路径，退回进程当前工作目录
  /// ——鸿蒙侧 DshLog.init 失败也只静默置 null（宪法：日志绝不影响业务）。
  ///
  /// 2026-11-25：原先这里硬编码 `/data/data/com.dsh.dshchat/files/dsh.log`，
  /// 鸿蒙端没有这个路径 → 文件日志在鸿蒙上一直是空的。
  ///
  /// 鸿蒙端由原生插件回传 `filesDir`（DshDevice.filesDir）→ 日志落在
  /// 沙盒私有目录；拿不到时退回相对路径。
  static String resolvePath({String? filesDir}) {
    if (filesDir != null && filesDir.isNotEmpty) {
      return '$filesDir/$fileName';
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      return '$androidFilesDir/$fileName';
    }
    return fileName;
  }

  /// Android 应用私有 files 目录（原生通道不提供 filesDir 时兜底）。
  static const String androidFilesDir = '/data/data/com.dsh.dshchat/files';

  /// main() 里初始化；失败静默（日志绝不能影响业务）。
  static void init(String path) {
    try {
      _file = File(path);
      _file?.parent.createSync(recursive: true);
      _file?.writeAsStringSync(
        '---- session ${DateTime.now().toIso8601String()} ----\n',
        mode: FileMode.append,
      );
    } catch (_) {
      _file = null;
    }
  }

  /// 单文件上限 2 MiB：超了只保留尾部 —— 诊断关心「刚发生了什么」，
  /// 不是几小时前的全量（真机 debug 包 `run-as cat` 读整份会卡）。
  static const int maxBytes = 2 * 1024 * 1024;

  /// 裁剪不是「一超就剪」：剪完仍可能刚好越线，那样每写一行就要整份读 + 整份写
  /// （2 MiB × 每行 → UI 线程直接卡死，真机表现为 ANR）。留 25% 余量，摊到
  /// 每 ~512 KiB 才重写一次。
  static const int trimAtBytes = maxBytes + maxBytes ~/ 4;

  /// 同一句在这个窗口内重复只计数、不落盘：日志打点在每帧路径上，
  /// 不断重复的帧会把文件刷满并且把真正的现场挤出视野。
  static const Duration dedupeWindow = Duration(seconds: 2);

  static String? _lastMsg;
  static DateTime? _lastAt;
  static int _suppressed = 0;

  /// 纯判据（单测直接喂时间，不碰文件系统）：同一条消息在窗口内重复就抑制。
  static bool shouldSuppress(String msg, String? last, DateTime? lastAt, DateTime now) =>
      last == msg && lastAt != null && now.difference(lastAt) < dedupeWindow;

  /// 纯函数：内容超过 [limit] 时返回「该保留的起点偏移」（对齐到下一行首），否则 0。
  static int trimOffset(String content, int limit) {
    if (limit <= 0 || content.length <= limit) return 0;
    final cut = content.length - limit;
    final nl = content.indexOf('\n', cut);
    return nl < 0 ? content.length : nl + 1;
  }

  static String _stamp(DateTime now) =>
      now.toIso8601String().substring(11, 23);

  static void w(String msg) {
    if (!enabled) return;
    _write(msg);
  }

  /// 致命异常专用：**无视「诊断日志」开关**照写。
  ///
  /// 理由：开关是给每帧打点降噪/降耗用的（用户会关掉），但「渲染出错只能看到一块灰」
  /// 这种一次性现场不写就等于没有证据（2026-12-12 真机 `diagLog=false`，日志文件里
  /// 只剩会话头）。这条只在未捕获异常时触发，不在任何帧路径上，不参与去重。
  static void fatal(String msg) => _write(msg);

  static void _write(String msg) {
    final now = DateTime.now();
    if (shouldSuppress(msg, _lastMsg, _lastAt, now)) {
      _suppressed++;
      _lastAt = now;
      return;
    }
    _lastMsg = msg;
    _lastAt = now;
    try {
      final file = _file;
      if (file == null) return;
      final buffer = StringBuffer();
      if (_suppressed > 0) {
        buffer.write('${_stamp(now)} （上一条重复 $_suppressed 次）\n');
        _suppressed = 0;
      }
      buffer.write('${_stamp(now)} $msg\n');
      if (file.existsSync() && file.lengthSync() > trimAtBytes) {
        final kept = file.readAsStringSync();
        file.writeAsStringSync(kept.substring(trimOffset(kept, maxBytes)));
      }
      file.writeAsStringSync(buffer.toString(), mode: FileMode.append);
    } catch (_) {}
  }

  /// 设置页「读日志」：返回文件全部文本；无文件/读失败返回空串（不抛）。
  static String read() {
    try {
      return _file?.readAsStringSync() ?? '';
    } catch (_) {
      return '';
    }
  }

  /// 日志当前字节数（设置页显示「1.2 MB / 2 MB」用）；无文件返回 0。
  static int bytes() {
    try {
      final f = _file;
      if (f == null || !f.existsSync()) return 0;
      return f.lengthSync();
    } catch (_) {
      return 0;
    }
  }

  /// 「1.2 MB / 2 MB」。
  static String sizeLabel() => '${_fmtBytes(bytes())} / ${_fmtBytes(maxBytes)}';

  /// 分享/复制只带尾部：整份 2 MiB 走系统分享 Intent 容易被截断
  /// （Android binder 有 1 MiB 级上限，参考实现里剪贴板 2 MiB 就被截），
  /// 诊断关心的是「刚发生了什么」。返回按行首对齐的尾部文本。
  static String tailText([int limit = 200 * 1024]) {
    final all = read();
    if (limit <= 0) return '';
    final offset = trimOffset(all, limit);
    return offset == 0 ? all : all.substring(offset);
  }

  /// 清空日志（设置页「清空」）：截断文件、复位去重计数。
  /// 返回清掉的字节数；失败返回 -1，不抛。
  static int clear() {
    try {
      final f = _file;
      final before = (f != null && f.existsSync()) ? f.lengthSync() : 0;
      _lastMsg = null;
      _lastAt = null;
      _suppressed = 0;
      f?.writeAsStringSync('');
      return before;
    } catch (_) {
      return -1;
    }
  }

  static String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
    return '${(kb / 1024).toStringAsFixed(1)} MB';
  }
}
