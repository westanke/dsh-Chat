// 测试全局引导（Flutter 约定文件，test/ 下所有用例自动生效）。
//
// 2026-12-12 起界面文案走 L10n 字典：不加载字典时 widget 会显示键名，所有
// 「断言中文」的用例会一起挂。这里直接从磁盘加载字典并锁定中文
// （测试环境平台语言默认 en_US，跟随系统会切到英文）。
//
// 注意：这里**不**调 `TestWidgetsFlutterBinding.ensureInitialized()`——
// 那会把 HttpClient 换成「一律回 400」的假实现，探活 / 直连 / 413 这类
// 真起本地 HttpServer 的用例会全挂（widget 用例自己会初始化 binding）。
import 'dart:async';

import 'package:dshchat/design/l10n.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await L10n.debugLoadFromDisk();
  LocaleController.instance.debugForce(AppLanguage.zh);
  await testMain();
}
