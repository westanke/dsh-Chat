/// 客户端环境简报：告诉桥「这一轮是谁在驱动」（用户 2026-12-12 口径）。
///
/// 只做**申报**，不规定桥怎么用：桥可以据此把一行 `<client-brief>` 注入
/// 模型上下文（窄屏少用宽表、知道有分享/TTS/相机、标题按客户端语言生成），
/// 也可以只写进审计日志。因此这里的内容必须真、短、可省略：
/// - 字段固定顺序、单行 JSON，缺的字段直接不写（不编造）；
/// - 值都做长度上限，防止异常系统串把请求头顶爆；
/// - 关掉设置开关后**一个字节都不带**（与未实现前逐字相同）。
///
/// 运行时开销：整包只组装一次（屏幕尺寸/语言/主题/字号变了才重算），
/// `appVersion` 本身也已被 [DshPlatform] 缓存。
library;

import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../design/app_settings.dart';
import '../design/l10n.dart';
import 'platform.dart';

class ClientBrief {
  ClientBrief._();

  /// 请求头名。WS 握手与 REST 共用（桥侧按白名单解析）。
  static const String header = 'X-DSH-Client';

  /// 产品名（不含厂商品牌，与包名同源）。
  static const String productName = 'dsh-chat';

  static String? _cached;
  static String _cachedSignature = '';

  /// 当前是否申报（设置页「向桥申报客户端环境」）。
  static bool get enabled => appSettings.clientBrief;

  /// 请求头增量：关掉或组装失败时返回空表，调用方直接 `...` 展开即可。
  static Future<Map<String, String>> headers() async {
    final json = await payload();
    return json == null ? const <String, String>{} : {header: json};
  }

  /// 单行 JSON；关掉开关或根本组装不出来时返回 null。
  ///
  /// 失败一律**降级为不带头**（而不是抛）：简报是锦上添花，不能因为它
  /// 让连接/请求失败。纯 Dart 单测没有 binding 时走的就是这条路。
  static Future<String?> payload({bool forceRebuild = false}) async {
    if (!enabled) return null;
    final signature = _signature();
    if (!forceRebuild && _cached != null && _cachedSignature == signature) {
      return _cached;
    }
    try {
      String? version;
      try {
        version = await DshPlatform.appVersion();
      } catch (_) {
        // 无 binding / 原生通道缺失：版本字段省略，其余照发。
        version = null;
      }
      final screen = _screen();
      final map = describe(
        version: version,
        platform: defaultTargetPlatform.name,
        osVersion: Platform.operatingSystemVersion,
        locale: L10n.acceptLanguage,
        theme: appSettings.themeMode.name,
        fontScale: appSettings.effectiveFontScale,
        width: screen.width,
        height: screen.height,
        dpr: screen.dpr,
      );
      _cached = jsonEncode(map);
      _cachedSignature = signature;
      return _cached;
    } catch (e) {
      debugPrint('客户端简报组装失败：$e');
      return null;
    }
  }

  /// 纯函数：拼简报字典（顺序即输出顺序，便于桥侧 diff 与单测断言）。
  @visibleForTesting
  static Map<String, Object?> describe({
    String? version,
    required String platform,
    required String osVersion,
    required String locale,
    required String theme,
    required double fontScale,
    required double width,
    required double height,
    required double dpr,
  }) {
    final os = _clip(osVersion.replaceAll(RegExp(r'\s+'), ' ').trim(), 48);
    return <String, Object?>{
      'name': productName,
      'platform': _clip(platform.toLowerCase(), 16),
      if (version != null && version.trim().isNotEmpty)
        'version': _clip(version.trim(), 32),
      if (os.isNotEmpty) 'osVersion': os,
      'locale': _clip(locale, 16),
      'theme': _clip(theme, 8),
      'fontScale': double.parse(fontScale.toStringAsFixed(2)),
      if (width > 0 && height > 0)
        'screen': <String, Object?>{
          'w': width.round(),
          'h': height.round(),
          'dpr': double.parse(dpr.toStringAsFixed(2)),
        },
    };
  }

  /// 缓存签名：影响内容的环境量（不含版本，版本整包不变）。
  static String _signature() {
    final s = _screen();
    return '${s.width}x${s.height}@${s.dpr}|${L10n.acceptLanguage}'
        '|${appSettings.themeMode.name}|${appSettings.effectiveFontScale}';
  }

  static ({double width, double height, double dpr}) _screen() {
    try {
      final views = WidgetsBinding.instance.platformDispatcher.views;
      if (views.isEmpty) return (width: 0, height: 0, dpr: 1);
      final v = views.first;
      final dpr = v.devicePixelRatio;
      final physical = v.physicalSize;
      if (dpr <= 0) return (width: 0, height: 0, dpr: 1);
      return (
        width: physical.width / dpr,
        height: physical.height / dpr,
        dpr: dpr,
      );
    } catch (_) {
      // 没有 binding（纯 Dart 单测 / 极早期调用）：省略 screen 字段。
      return (width: 0, height: 0, dpr: 1);
    }
  }

  static String _clip(String v, int max) =>
      v.length <= max ? v : v.substring(0, max);

  /// 只给测试用：清缓存（避免用例之间串状态）。
  @visibleForTesting
  static void debugReset() {
    _cached = null;
    _cachedSignature = '';
  }
}
