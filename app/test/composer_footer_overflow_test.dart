/// 输入条第二行（footer）不溢出的回归（2026-12-12 真机 `OVERFLOWED BY 18 PIXELS`）。
///
/// 真机组合：346dp 屏、输入条内宽 322dp、**既有模型 chip 又有定时键**，
/// 且输入超过可见行数 → footer 右端多出「展开编辑」出口键（圆键 36 + 2dp 留白）。
/// 这时 footer 的可用宽只剩 ~158dp，而 chip 的固定上限是 140dp，
/// 136 + 38 = 174 > 166 → RenderFlex 横向溢出（真机截图里那条黄色斜纹 + 红字）。
///
/// 修法：`_footer` 套 `LayoutBuilder`，chip 上限收到「可用宽 − 出口键宽」。
/// 用例口径：把宽度复刻成真机那种，长文本让出口键出现，然后断言
/// `tester.takeException()` 为空 —— RenderFlex 溢出会被报成 FlutterError，
/// 所以「不溢出」本身就是可断言的事实。
library;

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/composer.dart';
import 'package:dshchat/ui/composer_status.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// 真机可见宽 345dp（Mate X6 346dp）、输入条内宽 322dp（两侧各 12dp 边距）。
  Future<void> pump(WidgetTester tester, {double width = 322}) async {
    tester.view.physicalSize = const Size(1080, 2440);
    tester.view.devicePixelRatio = 3.13;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: width,
              child: Composer(
                colors: DsColors(true),
                onSend: (_) {},
                onSendWithImages: (_, _) {},
                onCancel: () {},
                onCommand: (_) {},
                showSchedule: true,
                modelLabel: 'deepseek-flash',
                onPickModel: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// 长到超过可见行数（`Composer.linesFor` 上限），footer 才会多出出口键。
  const longText =
      'line\nline\nline\nline\nline\nline\nline\nline\n'
      'line\nline\nline\nline\n';

  testWidgets('真机窄宽 + 出口键：footer 不横向溢出', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), longText);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('chip 会被收窄，仍不硬撑到 140 上限', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), longText);
    await tester.pumpAndSettle();
    final chip = tester.getSize(find.byType(ComposerModelChip));
    expect(chip.width, lessThan(DsSpacing.composerModelChipMaxWidth));
    // 且整条 footer 内容不超出输入条：chip 右缘 + 出口键 38dp ≤ 322。
    expect(chip.width + 38, lessThanOrEqualTo(322));
    expect(tester.takeException(), isNull);
  });

  testWidgets('更窄（300dp）也不溢出', (tester) async {
    await pump(tester, width: 300);
    await tester.enterText(find.byType(TextField), longText);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
