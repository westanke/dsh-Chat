/// 粘贴长文本 → 附件（对照 asulada/dsh-chat 的 `ui/composer_paste.dart`）。
///
/// 为什么不在输入框里塞几万行：多行输入框被 clamp 到 6 行，长文贴进来
/// 只剩一截可见，光标滚动与全选删除都变得难用；桥的 message 帧也有上限。
/// 转成附件后正文只留干净的一段，附件走 `file-upload-*` 通道上传。
///
/// 纯函数，无 Flutter 依赖，单测 `test/composer_paste_test.dart` 直接调。
library;

import '../design/l10n.dart';

/// 插入内容超过这么多字节就转成附件。
const int kPasteFileThresholdBytes = 8 * 1024;

/// 或者超过这么多行（短行但很长的代码/日志）。
const int kPasteFileThresholdLines = 200;

/// 一次粘贴是否该转成附件。
bool shouldPasteAsFile(String inserted) {
  if (inserted.length >= kPasteFileThresholdBytes) return true;
  var lines = 1;
  for (final unit in inserted.codeUnits) {
    if (unit == 10) lines++;
    if (lines >= kPasteFileThresholdLines) return true;
  }
  return false;
}

/// 从旧文本/新文本里找出「被插入的那一段」。
///
/// 只看一次编辑的前缀/后缀对消：粘贴通常是单次插入；替换选择区时
/// 也算插入（选择区本身已被删掉）。找不到唯一插入（多段同时变化）返回 null。
({String text, int at})? insertedPaste(String oldText, String newText) {
  if (newText.length <= oldText.length) return null;
  var prefix = 0;
  final maxPrefix = oldText.length < newText.length
      ? oldText.length
      : newText.length;
  while (prefix < maxPrefix && oldText[prefix] == newText[prefix]) {
    prefix++;
  }
  var suffix = 0;
  final maxSuffix = oldText.length - prefix;
  while (suffix < maxSuffix &&
      oldText[oldText.length - 1 - suffix] ==
          newText[newText.length - 1 - suffix]) {
    suffix++;
  }
  final inserted = newText.substring(prefix, newText.length - suffix);
  if (inserted.isEmpty) return null;
  return (text: inserted, at: prefix);
}

/// `粘贴-20261208-2145.txt`（本地时间，秒级够区分连续两次粘贴）。
String pastedFileName(DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  final stamp = L10n.tr('composer.s4', {
    'year': now.year,
    'month': two(now.month),
    'day': two(now.day),
  });
  return '$stamp-${two(now.hour)}${two(now.minute)}.txt';
}

/// 附件大小文案：`1.2 KB`。
String attachmentSizeLabel(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  return '${(kb / 1024).toStringAsFixed(1)} MB';
}
