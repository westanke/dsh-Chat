// 用户消息时间戳（2026-12-12 用户口径）：只在用户自己发的消息下方显示，
// 四档文案照上游 `asulada/dsh-Chat` 的 message_time.dart，不自创格式。
import 'package:dshchat/ui/message_time.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 12, 22, 30);

  int at(DateTime t) => t.millisecondsSinceEpoch;

  test('同一天只给 HH:mm', () {
    expect(
      messageTimeLabel(at(DateTime(2026, 12, 12, 9, 5)), now: now),
      '09:05',
    );
    expect(
      messageTimeLabel(at(DateTime(2026, 12, 12, 0, 0)), now: now),
      '00:00',
    );
  });

  test('零点前后算两天，不能都当今天', () {
    // 23:59 与 00:01 差两分钟但不同天（真机上「今天」按日历日切）。
    expect(
      messageTimeLabel(at(DateTime(2026, 12, 11, 23, 59)), now: now),
      '昨天 23:59',
    );
    expect(
      messageTimeLabel(at(DateTime(2026, 12, 12, 0, 1)), now: now),
      '00:01',
    );
  });

  test('昨天带「昨天」前缀', () {
    expect(
      messageTimeLabel(at(DateTime(2026, 12, 11, 8, 7)), now: now),
      '昨天 08:07',
    );
  });

  test('同年更早给 M月d日', () {
    expect(
      messageTimeLabel(at(DateTime(2026, 3, 4, 15, 20)), now: now),
      '3月4日 15:20',
    );
  });

  test('跨年补年份', () {
    expect(
      messageTimeLabel(at(DateTime(2025, 12, 31, 23, 0)), now: now),
      '2025年12月31日 23:00',
    );
  });

  test('未来时间（桥与本机时钟偏差）按今天算，不显示「明天」', () {
    expect(
      messageTimeLabel(at(DateTime(2026, 12, 13, 1, 30)), now: now),
      '01:30',
    );
  });
}
