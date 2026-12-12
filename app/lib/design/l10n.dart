/// 界面语言（三档：跟随系统 / 简体中文 / English）。
///
/// 设计取舍：
/// - 文案存 `assets/l10n/{zh,en}.json`，键 → 文本；`L10n.tr('key')` 在任意上下文
///   （widget、bridge 层、静态表）都能用，不必把 BuildContext 传遍全仓。
/// - 语言切换走 [LocaleController]（ChangeNotifier），根 widget 监听后整树重建，
///   `L10n.tr` 在 build 期取值，因此不需要每个 widget 自己订阅。
/// - 跟随系统时读 `PlatformDispatcher.locale`，认不出退回中文（既有口径）。
///
/// 与官方客户端的差异：官方把语言放系统设置；我们三档（含跟随系统），
/// 连接页与设置页共用同一个控制器（用户 2026-12-12 口径）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

/// 语言三档。持久化存 `name` 不存 ordinal（同 app_settings 的既有纪律）。
enum AppLanguage {
  system('system'),
  zh('zh'),
  en('en');

  const AppLanguage(this.prefName);

  final String prefName;

  static AppLanguage fromPref(String? v) => AppLanguage.values.firstWhere(
    (e) => e.prefName == v,
    orElse: () => AppLanguage.system,
  );
}

/// 语言状态：单一来源，连接页 / 设置页共用。
class LocaleController extends ChangeNotifier {
  LocaleController._();

  static final LocaleController instance = LocaleController._();

  static const _prefsKey = 'dsh.language';

  AppLanguage _mode = AppLanguage.system;
  Locale _resolved = const Locale('zh');

  AppLanguage get mode => _mode;

  /// 实际生效的 locale（system 已解析成 zh/en）。
  Locale get locale => _resolved;

  /// 是否英文界面（`en` 生效）。
  bool get isEnglish => _resolved.languageCode == 'en';

  /// 发给桥的 `Accept-Language`（REST 与 WS 握手共用）。
  String get acceptLanguage => isEnglish ? 'en' : 'zh-CN';

  /// 从本地偏好恢复；`system` 档用平台语言解析。
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _mode = AppLanguage.fromPref(prefs.getString(_prefsKey));
    } catch (_) {
      _mode = AppLanguage.system;
    }
    _resolve();
  }

  /// 切换语言并持久化（失败不影响当前会话）。
  Future<void> setMode(AppLanguage mode) async {
    if (_mode == mode) return;
    _mode = mode;
    _resolve();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, mode.prefName);
    } catch (_) {
      // 持久化失败只影响下次启动，不打断界面切换。
    }
  }

  /// 测试与冷启动兜底：直接指定语言（不落盘）。
  @visibleForTesting
  void debugForce(AppLanguage mode) {
    _mode = mode;
    _resolve();
    notifyListeners();
  }

  void _resolve() {
    switch (_mode) {
      case AppLanguage.zh:
        _resolved = const Locale('zh');
      case AppLanguage.en:
        _resolved = const Locale('en');
      case AppLanguage.system:
        final sys = WidgetsBinding.instance.platformDispatcher.locale;
        _resolved = sys.languageCode == 'en'
            ? const Locale('en')
            : const Locale('zh');
    }
  }
}

/// 文案表：键 → 文本，中英各一份，缺键退回中文、再退回键名。
class L10n {
  L10n._();

  static Map<String, String> _zh = const {};
  static Map<String, String> _en = const {};
  static bool _loaded = false;

  static bool get loaded => _loaded;

  /// 启动时加载两份字典（asset 失败时保持空表，界面会显示键名而不是崩）。
  static Future<void> init() async {
    if (_loaded) return;
    try {
      final zh = await rootBundle.loadString('assets/l10n/zh.json');
      final en = await rootBundle.loadString('assets/l10n/en.json');
      _zh = _decode(zh);
      _en = _decode(en);
      _loaded = true;
    } catch (e) {
      debugPrint('L10n 字典加载失败：$e');
    }
  }

  static Map<String, String> _decode(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return map.map((k, v) => MapEntry(k, v.toString()));
  }

  /// 取当前语言文案；`{name}` 形式的占位由 [params] 替换。
  static String tr(String key, [Map<String, Object?>? params]) {
    final table = LocaleController.instance.isEnglish ? _en : _zh;
    var text = table[key] ?? _zh[key] ?? key;
    if (params != null && params.isNotEmpty) {
      params.forEach((k, v) {
        text = text.replaceAll('{$k}', '$v');
      });
    }
    return text;
  }

  /// 请求头用的 `Accept-Language`（桥据此分流 App 通道文案）。
  static String get acceptLanguage => LocaleController.instance.acceptLanguage;

  /// 只给测试用：从磁盘读字典（flutter_test 的全局引导用）。
  ///
  /// 不能用 [rootBundle]：`flutter_test_config` 里一旦
  /// `TestWidgetsFlutterBinding.ensureInitialized()`，整个测试进程的
  /// HttpClient 会被替换成「一律回 400」的假实现，探活/直连类用例全挂。
  /// 这里直接读工作目录下的 assets（`flutter test` 的 CWD 就是 app/）。
  @visibleForTesting
  static Future<void> debugLoadFromDisk({String dir = 'assets/l10n'}) async {
    _zh = _decode(File('$dir/zh.json').readAsStringSync());
    _en = _decode(File('$dir/en.json').readAsStringSync());
    _loaded = true;
  }

  /// 只给测试用：注入内存字典（不读 asset）。
  @visibleForTesting
  static void debugLoad(Map<String, String> zh, Map<String, String> en) {
    _zh = zh;
    _en = en;
    _loaded = true;
  }
}
