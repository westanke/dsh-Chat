// 未捕获异常钩子的回归用例（2026-12-12）。
//
// 起因：聊天页偶尔出现 #C4C4C4 平灰块，跟着内容滚、不把会话重进就一直不恢复。
// 查证 = Flutter release 版 `RenderErrorBox`（灰底 #F0C0C0C0 叠白 = #C4C4C4，正文
// 在 release 下被丢弃），即「某处 build/layout 抛了异常，而异常被吞掉」。
// 所以这里锁两件事：异常必须落到 dsh.log；错误块必须带摘要，别再是纯灰。

import 'dart:io';

import 'package:dshchat/bridge/dlog.dart';
import 'package:dshchat/bridge/error_capture.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('summarize', () {
    test('首行即详情，堆栈另起一行', () {
      final text = ErrorCapture.summarize(
        RangeError('boom'),
        StackTrace.fromString('#0 main (file:///x.dart:1:1)'),
      );
      expect(text.startsWith('RangeError'), isTrue);
      expect(text.contains('boom'), isTrue);
      expect(text.contains('#0 main'), isTrue);
    });

    test('空异常给占位，不抛', () {
      expect(ErrorCapture.summarize(null), contains('无消息'));
    });

    test('toString 抛异常时也不炸', () {
      expect(
        ErrorCapture.summarize(_BadToString()),
        contains('_BadToString: (无消息)'),
      );
    });

    test('超长文本按上限裁剪并加省略号', () {
      final text = ErrorCapture.summarizeDetails(
        FlutterErrorDetails(exception: 'x' * 9000),
      );
      expect(text.length, ErrorCapture.maxLoggedChars + 1);
      expect(text.endsWith('…'), isTrue);
    });

    test('toString 不带类型时补上类型前缀', () {
      expect(
        ErrorCapture.summarize(StateError('oops')).startsWith('StateError: '),
        isTrue,
      );
      expect(
        ErrorCapture.summarize(RangeError('bad')).startsWith('StateError: '),
        isFalse,
      );
    });

    test('带 informationCollector 时记下「哪个 widget 炸的」', () {
      final details = FlutterErrorDetails(
        exception: StateError('控制器已释放'),
        informationCollector: () => <DiagnosticsNode>[
          DiagnosticsNode.message(
            'The relevant error-causing widget was: TextField '
            'file:///w/lib/ui/composer_bar.dart:182:7',
          ),
        ],
      );
      final text = ErrorCapture.summarizeDetails(details);
      expect(text.contains('控制器已释放'), isTrue);
      expect(text.contains('composer_bar.dart:182'), isTrue);
    });

    test('informationCollector 自身抛异常时不影响其它信息', () {
      final details = FlutterErrorDetails(
        exception: StateError('本体还好'),
        informationCollector: () => throw StateError('collector 挂了'),
      );
      expect(ErrorCapture.summarizeDetails(details), contains('本体还好'));
    });
  });

  group('shortMessage', () {
    test('错误块摘要只留一句话且不超限', () {
      final details = FlutterErrorDetails(exception: StateError('y' * 400));
      final short = ErrorCapture.shortMessage(details);
      expect(short.length, ErrorCapture.maxShownChars + 1);
      expect(short.startsWith('StateError: Bad state: '), isTrue);
      expect(short.contains('\n'), isFalse);
    });
  });

  group('install', () {
    late Directory dir;
    late File log;

    setUp(() {
      // 临时目录不落 /tmp（工程纪律）：测试工作目录是 app/。
      dir = Directory('build/test')
        ..createSync(recursive: true);
      log = File('${dir.path}/error_capture_test.log')..writeAsStringSync('');
      DshLog.init(log.path);
    });

    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('FlutterError 落进 dsh.log，且错误块带摘要', () {
      ErrorCapture.install();
      expect(ErrorCapture.installed, isTrue);

      final details = FlutterErrorDetails(exception: StateError('灰块现场'));
      FlutterError.onError!(details);

      final text = log.readAsStringSync();
      expect(text.contains('[flutter]'), isTrue);
      expect(text.contains('灰块现场'), isTrue);

      final widget = ErrorCapture.buildErrorWidget(details);
      expect(widget, isA<ErrorWidget>());
      final box = widget as ErrorWidget;
      expect(box.message, contains('灰块现场'));
      expect(box.message, startsWith('渲染出错：'));
    });

    test('重复 install 不叠加（只装一次）', () {
      ErrorCapture.install();
      final once = FlutterError.onError;
      ErrorCapture.install();
      expect(identical(FlutterError.onError, once), isTrue);
    });
  });
}

class _BadToString {
  @override
  String toString() => throw StateError('toString 挂了');
}
