/// 消息时间戳（2026-12-12 用户口径）。
///
/// 用户口径与上游 `asulada/dsh-Chat` 的 `c8666c5` 不同：那边每条消息都挂时间，
/// 这边**只挂用户自己发的消息**，助手回复下方的时间行去掉（操作条右侧那个
/// 「重新生成」图标也一并去掉，用户原话「取消我们在你回复消息后面的重试，
/// 加在我发的消息里」）。
///
/// 数据不用新拉：历史装配时用户消息已经带 `startedAt`（`history_page.dart` 里
/// `startedAt: event.time`），本地乐观气泡在发出时补 `DateTime.now()`。
///
/// 文案口径（照上游 `message_time.dart` 的三档，不自创格式）：
/// 同一天 `HH:mm`；昨天 `昨天 HH:mm`；同年 `M月d日 HH:mm`；跨年补年份。
/// 消息列表绝大多数是当天往来，逐条写全日期会把每一行都撑长。
library;

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';

/// 一条消息的时间文案（[now] 仅供测试注入固定「今天」）。
String messageTimeLabel(int epochMs, {DateTime? now}) {
  final at = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final ref = now ?? DateTime.now();
  final hm = '${_two(at.hour)}:${_two(at.minute)}';
  final day = DateTime(at.year, at.month, at.day);
  final today = DateTime(ref.year, ref.month, ref.day);
  // 未来时间（桥与本机时钟有偏差）按「今天」走，不显示「明天」。
  final diff = today.difference(day).inDays;
  if (diff <= 0) return hm;
  if (diff == 1) return '昨天 $hm';
  if (at.year == ref.year) return '${at.month}月${at.day}日 $hm';
  return '${at.year}年${at.month}月${at.day}日 $hm';
}

String _two(int n) => n < 10 ? '0$n' : '$n';

/// 用户气泡下方的一行时间戳：右对齐贴着气泡右缘，caption 字号、三级文字色。
class MessageTimeLabel extends StatelessWidget {
  const MessageTimeLabel({super.key, required this.at, required this.colors});

  final int at;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: DsSpacing.messageTimeGap),
      child: Align(
        alignment: Alignment.centerRight,
        child: Text(
          messageTimeLabel(at),
          style: DsTypography.caption.copyWith(color: colors.labelTertiary),
        ),
      ),
    );
  }
}
