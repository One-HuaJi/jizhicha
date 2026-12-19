import 'package:flutter/material.dart';

import '../schedule_time.dart';
import '../ui_constants.dart';
import 'schedule_fit_layout.dart';
import 'schedule_peak_style.dart';

/// 课表左侧的节次与时间。宽屏每个小节占一行，手机窄列把起止时刻分行。
class ScheduleTimeCell extends StatelessWidget {
  const ScheduleTimeCell({
    super.key,
    required this.time,
    required this.mode,
    required this.peakShift,
    required this.isNarrow,
    this.plan,
  });

  final String time;
  final ScheduleTimeMode mode;
  final bool peakShift;
  final bool isNarrow;
  final ScheduleFitPlan? plan;

  @override
  Widget build(BuildContext context) {
    final match = RegExp(
      r'^(第([一二三四五六七八九十]+)(?:大)?节)(?:\s*[（(]([^）)]*)[）)])?',
    ).firstMatch(time);
    final main = match?.group(isNarrow && plan != null ? 2 : 1) ?? time;
    // 错峰作息也会调整第一大节，不能用第二大节是否显示徽标来决定。
    final sub = ScheduleTimeTable.formatSublessonLines(
      time,
      mode,
      includeLabels: false,
      peakShift: peakShift,
    );
    final rawSub = sub.isEmpty ? (match?.group(3) ?? '') : sub;
    final displaySub = isNarrow
        ? rawSub.replaceAll(RegExp('[–—]'), '\n')
        : rawSub;
    final cellHeight = plan?.rowHeight;
    final showSub = plan?.showTimeSub ?? true;
    final showBadge = plan?.showPeakBadge ?? true;
    final peakShiftCell = SchedulePeakStyle.badgeVisible(
      enabled: peakShift,
      time: time,
    );
    final colorScheme = Theme.of(context).colorScheme;
    final textScale = plan?.textScale ?? 1.0;
    final mainSize =
        (isNarrow ? AppDimens.timeCellMainNarrow : AppDimens.timeCellMainWide) *
        textScale;
    final subSize =
        (isNarrow ? AppDimens.timeCellSubNarrow : AppDimens.timeCellSubWide) *
        textScale;
    return Container(
      height: cellHeight,
      padding: EdgeInsets.symmetric(
        vertical: cellHeight == null ? 8 : 0,
        horizontal: 4,
      ),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withAlpha(150),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              main,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: mainSize,
                color: colorScheme.onSurface,
              ),
            ),
          ),
          if (showSub && displaySub.isNotEmpty) ...[
            const SizedBox(height: 2),
            // FittedBox 需要同时拿到宽度和剩余高度，避免四行时刻挤出矮行。
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  displaySub,
                  textAlign: TextAlign.center,
                  maxLines: 8,
                  style: TextStyle(
                    fontSize: subSize,
                    height: 1.22,
                    fontWeight: FontWeight.w500,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
          if (showBadge && peakShiftCell) ...[
            const SizedBox(height: 2),
            SchedulePeakBadge(fontSize: subSize * 0.92),
          ],
        ],
      ),
    );
  }
}
