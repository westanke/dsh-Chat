/// 未捕获异常落地：release 包出错时不再只剩一块看不懂的灰。
///
/// 背景（2026-12-12 真机反馈）：聊天页偶尔出现大片 **#C4C4C4 平灰块**，
/// 跟着内容滚、不刷新就一直不恢复。查证结论：那是 Flutter 自己的
/// `RenderErrorBox` —— 某次 build/layout 抛了异常，release 下
/// `_defaultErrorWidgetBuilder` 把消息丢掉、`backgroundColor` 取
/// `Color(0xF0C0C0C0)`（叠在纯白上正好 #C4C4C4），于是「内容位置」变成一块死灰。
/// 也就是说：灰块 = 有一个 widget 抛异常了，而 release 包把异常本身吞掉了。
///
/// 这里补两件事（都只做诊断，不改任何业务渲染）：
/// 1. `FlutterError.onError` / `PlatformDispatcher.onError` 全量写进 `DshLog`
///    （`dsh.log`，设置页可读、可分享），保留完整堆栈，2 MiB 环形裁剪由 DshLog 负责；
/// 2. `ErrorWidget.builder` 换成**带文字的**错误块：release 下也画出异常类型与首行，
///    用户截一张图就能定位是哪一块、什么异常，不用再赌 logcat 缓冲还在。
///
/// 纪律：这段代码运行在「框架刚炸过」的状态里，只用 framework 最底层原语，
/// 不碰主题、不碰 DsColors、不碰 L10n、不做任何 I/O 以外的假设。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'dlog.dart';

/// 安装诊断钩子（幂等；`main()` 里 DshLog.init 之后调一次）。
class ErrorCapture {
  ErrorCapture._();

  static bool _installed = false;

  /// 写进日志的堆栈上限：够看清调用链，又不会把 2 MiB 环形日志一次挤爆。
  static const int maxLoggedChars = 4000;

  /// 错误块上最多显示多少字（一行大约 40 个汉字，两行内够用）。
  static const int maxShownChars = 120;

  /// 日志里异常消息最多留几行（`FlutterError` 的 parts 常点名具体对象）。
  static const int maxLoggedLines = 8;

  /// 「出错现场」诊断最多留几条（通常就是 `The relevant error-causing widget was…`）。
  static const int maxInfoLines = 4;

  static bool get installed => _installed;

  /// 安装：捕获 build/layout/paint 异常与未捕获异步异常，并替换错误块。
  ///
  /// [presentError] 默认沿用 `FlutterError.presentError`（debug 下照常打印到
  /// 控制台；release 下它会走 debugPrint → 系统日志，保留原有行为）。
  static void install({FlutterExceptionHandler? presentError}) {
    if (_installed) return;
    _installed = true;

    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      try {
        DshLog.fatal('[flutter] ${summarizeDetails(details)}');
      } catch (_) {
        // 诊断绝不能再抛。
      }
      try {
        (presentError ?? previous ?? FlutterError.presentError)(details);
      } catch (_) {
        // 同上。
      }
    };

    final onPlatformError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      try {
        DshLog.fatal('[uncaught] ${summarize(error, stack)}');
      } catch (_) {}
      return onPlatformError?.call(error, stack) ?? false;
    };

    ErrorWidget.builder = (details) => buildErrorWidget(details);
  }

  /// 错误块：release 下默认实现只画灰底，这里把摘要也画出来。
  ///
  /// `RenderErrorBox` 只要 message 非空就会尝试绘制（失败也只吞掉自己的异常），
  /// 所以这不会把界面带得更崩。
  static Widget buildErrorWidget(FlutterErrorDetails details) {
    String message;
    try {
      message = '渲染出错：${shortMessage(details)}';
    } catch (_) {
      message = '渲染出错';
    }
    return ErrorWidget.withDetails(message: message);
  }

  /// 一句话摘要：异常类型 + 首行，裁到 [maxShownChars]。
  static String shortMessage(FlutterErrorDetails details) {
    Object? exception;
    try {
      exception = details.exception;
    } catch (_) {
      exception = null;
    }
    final text = exception == null ? summarize(details) : summarize(exception);
    return _clip(text, maxShownChars);
  }

  /// 日志用摘要：类型 + 消息 + 「哪个 widget 炸的」+ 堆栈（整体裁到 [maxLoggedChars]）。
  static String summarizeDetails(FlutterErrorDetails details) {
    final buffer = StringBuffer();
    try {
      buffer.write(details.context?.toString() ?? 'FlutterError');
      buffer.write(' | ');
    } catch (_) {}
    buffer.write(summarize(details.exception));
    // `informationCollector` 是框架给的「The relevant error-causing widget was…」
    // 那一段：没有它只知道异常类型、不知道是**哪个 widget/哪一行**炸的
    // （2026-12-12 真机就卡在这里，只能靠 Extra 推断输入框）。
    final info = _informationText(details);
    if (info.isNotEmpty) {
      buffer.write('\n');
      buffer.write(info);
    }
    final stack = details.stack;
    if (stack != null) {
      final frames = stack.toString().trimRight();
      if (frames.isNotEmpty) {
        buffer.write('\n$frames');
      }
    }
    return _clip(buffer.toString(), maxLoggedChars);
  }

  /// 取「出错现场」的诊断文本（框架的 `informationCollector`），最多 [maxInfoLines] 条。
  static String _informationText(FlutterErrorDetails details) {
    try {
      final collector = details.informationCollector;
      if (collector == null) return '';
      final parts = <String>[];
      for (final node in collector()) {
        final text = node.toString().trim();
        if (text.isNotEmpty) parts.add(text);
      }
      return parts.take(maxInfoLines).join('\n');
    } catch (_) {
      return '';
    }
  }

  /// 纯函数（单测直接喂异常）：`<type>: <首行>` + 换行 + 堆栈。
  static String summarize(Object? error, [StackTrace? stack]) {
    final buffer = StringBuffer();
    final type = error == null ? 'error' : error.runtimeType.toString();
    var detail = '';
    try {
      detail = error?.toString() ?? '';
    } catch (_) {
      detail = '';
    }
    // `toString()` 第一行通常已经带类型（如 `RangeError (index)`），别再重复；
    // 不带的话（如 `StateError` 的 `Bad state: …`）补上，方便一眼认出异常种类。
    //
    // 后面的行不能丢：`FlutterError` 把关键现场放在 parts 里
    // （如「Duplicate GlobalKey」后面两段会点名具体是哪个 GlobalKey 挂了两次），
    // 只留首行等于把唯一的线索扔了。真机现场（2026-12-12）就是这么丢掉过一次。
    final lines = detail
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .take(maxLoggedLines)
        .toList();
    final firstLine = lines.isEmpty ? '' : lines.first;
    if (firstLine.isEmpty) {
      buffer.write('$type: (无消息)');
    } else if (firstLine.startsWith(type)) {
      buffer.write(firstLine);
    } else {
      buffer.write('$type: $firstLine');
    }
    for (final line in lines.skip(1)) {
      buffer.write('\n  $line');
    }
    if (stack != null) {
      final frames = stack.toString().trimRight();
      if (frames.isNotEmpty) {
        buffer.write('\n$frames');
      }
    }
    return buffer.toString();
  }

  static String _clip(String text, int limit) {
    if (text.length <= limit) return text;
    return '${text.substring(0, limit)}…';
  }
}
