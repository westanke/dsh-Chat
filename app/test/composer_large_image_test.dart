/// 大于 8MiB 图片的遗留拦截回归（2026-12-18）。
///
/// 8MiB 只是内联 base64 的口径；桥支持 image-binary-v1 时图片走二进制帧，
/// 不受这道限制。chat_state.send 已有上传与回落逻辑，这里钉住入口判据。
library;

import 'package:dshchat/ui/composer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const mib = 1024 * 1024;

  test('无二进制通道时仍按 8MiB 遗留口径拦截', () {
    expect(shouldRejectLargeImageByLegacyLimit(9 * mib, binaryImages: false), isTrue);
    expect(shouldRejectLargeImageByLegacyLimit(8 * mib, binaryImages: false), isFalse);
    expect(shouldRejectLargeImageByLegacyLimit(7 * mib, binaryImages: false), isFalse);
  });

  test('有 image-binary-v1 时不拦大图（含远超 8MiB 的）', () {
    expect(shouldRejectLargeImageByLegacyLimit(9 * mib, binaryImages: true), isFalse);
    expect(shouldRejectLargeImageByLegacyLimit(50 * mib, binaryImages: true), isFalse);
  });
}
