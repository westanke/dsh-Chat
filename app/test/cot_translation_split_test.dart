// 长文分段翻译（2026-12-12 用户报「翻译没一次成功过」）。
//
// 宿主的单次上限是 `translator.maxTextChars`（默认 4000 个 UTF-16 单元），
// 旧实现遇到超长正文直接回「太长」；现在按段落/句子/硬切分段，翻完再拼。
// 这里只测分段函数的边界：不连桥，不比译文质量。

import 'package:dshchat/bridge/cot_translation.dart';
import 'package:dshchat/design/l10n.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('splitForTranslation', () {
    test('不超限时原样一段', () {
      final out = splitForTranslation('这是一段正文。', 4000);
      expect(out, ['这是一段正文。']);
    });

    test('空串回空表', () {
      expect(splitForTranslation('   ', 4000), isEmpty);
    });

    test('按空行分段，每段都不超预算', () {
      final para = '段落内容' * 120; // 480 个字符
      final text = List.filled(6, para).join('\n\n');
      final out = splitForTranslation(text, 1000);
      expect(out.length, greaterThan(1));
      for (final c in out) {
        expect(c.runes.length, lessThanOrEqualTo(750)); // 预算 = max * 3/4
      }
      // 内容不丢：拼回去（去掉分段引入的空白）与原文一致。
      expect(out.join().replaceAll('\n', ''), text.replaceAll('\n', ''));
    });

    test('单段超限时按句末标点切，句子尽量完整', () {
      final text = List.filled(40, '这一句用来测试句子边界是否被保留。').join();
      final out = splitForTranslation(text, 200);
      expect(out.length, greaterThan(1));
      for (final c in out) {
        expect(c.runes.length, lessThanOrEqualTo(150));
        expect(c.endsWith('。'), isTrue);
      }
    });

    test('没有标点的长串硬切，且不拆代理对', () {
      final text = '😀' * 1000;
      final out = splitForTranslation(text, 100);
      expect(out.length, greaterThan(1));
      for (final c in out) {
        expect(c.runes.length, lessThanOrEqualTo(75));
        // 每个 code unit 配对都不能断：字符数 = rune 数。
        expect(c.runes.length, c.length ~/ 2);
      }
      expect(out.join(), text);
    });

    test('maxChars 非正数时退回 4000 的预算', () {
      final text = 'x' * 10000;
      final out = splitForTranslation(text, 0);
      expect(out.length, greaterThan(1));
      expect(out.join(), text);
    });
  });

  group('resolveTargetLanguage（auto 必须展开成具体语言）', () {
    test('显式配置原样透传', () {
      expect(resolveTargetLanguage('ja', englishUi: false), 'ja');
      expect(resolveTargetLanguage('zh-Hant', englishUi: true), 'zh-Hant');
    });

    test('auto / 空串按界面语言展开', () {
      expect(resolveTargetLanguage('auto', englishUi: false), 'zh-Hans');
      expect(resolveTargetLanguage('AUTO', englishUi: false), 'zh-Hans');
      expect(resolveTargetLanguage('', englishUi: false), 'zh-Hans');
      expect(resolveTargetLanguage('auto', englishUi: true), 'en');
    });

    test('不传 englishUi 时读当前界面语言（默认中文）', () {
      LocaleController.instance.debugForce(AppLanguage.zh);
      expect(resolveTargetLanguage('auto'), 'zh-Hans');
      LocaleController.instance.debugForce(AppLanguage.en);
      expect(resolveTargetLanguage('auto'), 'en');
      LocaleController.instance.debugForce(AppLanguage.zh);
    });
  });
}
