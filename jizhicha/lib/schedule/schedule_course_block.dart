import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_settings.dart';
import '../ui_constants.dart';
import 'schedule_cell_layout.dart';
import 'schedule_course_colors.dart';
import 'schedule_course_detail.dart';
import 'schedule_fit_layout.dart';
import 'schedule_peak_style.dart';

/// 一个课块。整表只决定行高，每门课根据自己的文字和实际格宽排版。
class ScheduleCourseBlock extends StatelessWidget {
  const ScheduleCourseBlock({
    super.key,
    required this.course,
    this.isNarrow = false,
    this.highlighted = false,
    this.settings,
    this.density,
  });

  final Map<String, String> course;
  final bool isNarrow;
  final bool highlighted;
  final AppSettings? settings;
  final ScheduleFitPlan? density;

  // 教务原文可能是「1-4,9-12(周)[03-04节]」。保留分段、单双周等限定，
  // 只删除重复的节次标注和括号，详情页仍显示原文。
  static final _lessonSuffix = RegExp(r'\[\s*\d+[\d,\s-]*节\s*\]');
  static final _weekUnit = RegExp(r'[（(]周[）)]');

  String get _weeks {
    final raw = (course['weeks'] ?? '')
        .replaceAll(_lessonSuffix, '')
        .replaceAll(_weekUnit, '周')
        .trim();
    if (raw.isEmpty || raw.contains('周')) return raw;
    return '$raw周';
  }

  @override
  Widget build(BuildContext context) {
    final s = settings ?? AppSettings();
    final name = (course['name'] ?? '').trim();
    final teacher = (course['teacher'] ?? '').trim();
    final room = (course['room'] ?? '').trim();
    final weeks = _weeks;
    final scheme = Theme.of(context).colorScheme;
    final fill = ScheduleCourseColors.fill(
      enabled: s.courseColorEnabled,
      highlighted: highlighted,
      scheme: scheme,
      courseName: name,
    );
    final nameInk = ScheduleCourseColors.nameInk(
      enabled: s.courseColorEnabled,
      highlighted: highlighted,
      scheme: scheme,
      courseName: name,
    );
    final subInk = ScheduleCourseColors.subInk(
      enabled: s.courseColorEnabled,
      highlighted: highlighted,
      scheme: scheme,
      courseName: name,
    );

    final plan = density?.compressed == true ? density : null;
    final radius = ScheduleCellLayout.blockRadius(s.courseCellFill);
    final margin = ScheduleCellLayout.blockMargin(s.courseCellFill);
    final delta = (s.scheduleTextSize - 1).toDouble();
    // 矮行也保留可读的字号，空间不足时先并排、再减少文字行数。
    final nameSize = isNarrow
        ? AppDimens.courseNameNarrow + 1 + delta
        : AppDimens.courseNameWide + delta;
    final subSize = isNarrow
        ? AppDimens.courseSubNarrow + 1.5 + delta
        : AppDimens.courseSubWide + delta;
    final titleStyle = TextStyle(
      fontWeight: FontWeight.w700,
      fontSize: nameSize,
      height: 1.2,
      color: name.isEmpty ? subInk : nameInk,
    );
    final subStyle = TextStyle(fontSize: subSize, height: 1.15, color: subInk);
    final peak = SchedulePeakStyle.courseHint(
      enabled: s.peakShiftEnabled,
      time: course['time'] ?? '',
      room: room,
    );

    return Container(
      margin: margin,
      height: plan == null ? null : plan.rowHeight! - (margin?.vertical ?? 0),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: radius,
          onTap: () => ScheduleCourseDetailDialog.show(
            context,
            course: course,
            settings: s,
          ),
          child: Ink(
            decoration: BoxDecoration(color: fill, borderRadius: radius),
            child: LayoutBuilder(
              builder: (context, box) {
                final fixed = plan != null && box.hasBoundedHeight;
                final padding = ScheduleCellLayout.coursePadding(
                  width: box.maxWidth,
                  height: fixed ? box.maxHeight : null,
                );
                final bounds = box.deflate(padding);
                final content = _CourseContent(
                  title: _Line(name.isEmpty ? '(未知课程)' : name, titleStyle),
                  teacher: teacher.isEmpty
                      ? null
                      : _Line('@$teacher', subStyle),
                  room: room.isEmpty ? null : _Line(room, subStyle),
                  weeks: weeks.isEmpty ? null : _Line(weeks, subStyle),
                  peak: peak == null
                      ? null
                      : _Line.peak(
                          peak,
                          subStyle.copyWith(
                            color: SchedulePeakStyle.accentFor(fill),
                          ),
                        ),
                );
                return Padding(
                  padding: padding,
                  child: fixed && bounds.hasBoundedWidth
                      ? content.fit(context, bounds.biggest)
                      : content.natural(),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// 同一门课的显示顺序与空间取舍。每次布局新建，测量只在等高模式下进行。
class _CourseContent {
  _CourseContent({
    required this.title,
    this.teacher,
    this.room,
    this.weeks,
    this.peak,
  });

  final _Line title;
  final _Line? teacher;
  final _Line? room;
  final _Line? weeks;
  final _Line? peak;

  List<_Line> get _fields => [title, ?teacher, ?room, ?weeks, ?peak];

  Widget natural() => Column(
    mainAxisSize: MainAxisSize.min,
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 2,
    children: [for (final field in _fields) field.build()],
  );

  Widget fit(BuildContext context, Size size) {
    if (size.isEmpty) return const SizedBox.shrink();
    final fields = _fields;
    for (final field in fields) {
      field.measure(context, size.width);
    }
    const gap = 1.0;
    const inlineGap = 6.0;
    // 限制等比缩小幅度。即使是很长的课程名，也不能把整格缩成几像素的小字。
    const minScale = 0.9;
    final budget = size.height / minScale;
    var width = size.width;
    final rows = <List<_Line>>[];

    double arrange({bool inline = true}) {
      rows.clear();
      var height = 0.0;
      for (final field in fields) {
        if (field.lines == 0) continue;
        final previous = rows.lastOrNull;
        if (inline &&
            previous != null &&
            previous.length == 1 &&
            previous.first != title &&
            previous.first.lines == 1 &&
            field.lines == 1 &&
            previous.first.width + inlineGap + field.width <= width) {
          height += math.max(0.0, field.height - previous.first.height);
          previous.add(field);
        } else {
          rows.add([field]);
          height += field.height + gap;
        }
      }
      return height - gap;
    }

    // 桌面优先逐行显示。高度紧张时同一行可以放下教师和地点、周次和错峰时刻。
    var height = arrange(inline: false);
    if (height > size.height) height = arrange();
    if (height > budget) {
      // 先按最低可读字号重新折行。窄格有时多放一个字就能省下整行。
      width = size.width / minScale;
      for (final field in fields) {
        field.measure(context, width);
      }
      height = arrange();
    }
    if (height > budget && peak != null) {
      final hint = peak!.hint!;
      final start = hint.body.split(RegExp(r'[–\n-]')).first.trim();
      fields.last = _Line.peak(
        SchedulePeakHint(label: hint.label, body: start),
        peak!.style,
      )..measure(context, width);
      height = arrange();
    }

    // 先减少超长字段的换行，保留每个字段。只有连一行也容不下时才省略次要项。
    // 错峰时间与分段周次要么完整展示，要么在详情中查看，不显示半截时刻。
    for (final field in [teacher, title, room]) {
      if (field == null || height <= budget) continue;
      final limit = field == title ? 2 : 1;
      while (field.lines! > limit && height > budget) {
        field.lines = field.lines! - 1;
        height = arrange();
      }
    }
    if (height > budget && title.lines! > 1) {
      title.lines = 1;
      height = arrange();
    }
    if (height > budget) {
      final omitted = <(_Line, int)>[];
      for (final field in [
        teacher,
        weeks,
        room,
        if (peak != null) fields.last,
      ]) {
        if (field == null || height <= budget) continue;
        omitted.add((field, field.lines!));
        field.lines = 0;
        height = arrange();
      }
      // 同一行原本可能有两个字段。删掉一项未必能省下整行，
      // 留有横向空间时把能并排显示的内容补回来。
      for (final (field, lines) in omitted.reversed) {
        field.lines = lines;
        if (arrange() > budget) field.lines = 0;
      }
      arrange();
    }

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: gap,
          children: [
            for (final row in rows)
              if (row.length == 1)
                row.first.build()
              else
                Row(
                  spacing: inlineGap,
                  children: [for (final field in row) field.build()],
                ),
          ],
        ),
      ),
    );
  }
}

/// 用实际字体、字号和系统缩放测量一次。每个字段可以自然换行，错峰提示另有底色。
class _Line {
  _Line(this.value, this.style) : hint = null;
  _Line.peak(SchedulePeakHint data, this.style)
    : value = data.text,
      hint = data;

  final String value;
  final TextStyle style;
  final SchedulePeakHint? hint;
  int? lines;
  late double width;
  late double _lineHeight;
  double get height => _lineHeight * lines! + (hint == null ? 0 : 2);

  TextSpan get _span => hint == null
      ? TextSpan(text: value)
      : TextSpan(
          children: [
            TextSpan(
              text: hint!.label,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            TextSpan(
              text: ' ${hint!.body}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ],
        );

  void measure(BuildContext context, double maxWidth) {
    final inset = hint == null ? 0.0 : 4.0;
    final painter = TextPainter(
      text: TextSpan(
        style: DefaultTextStyle.of(context).style.merge(style),
        children: [_span],
      ),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      locale: Localizations.maybeLocaleOf(context),
    )..layout(maxWidth: math.max(1.0, maxWidth - inset));
    lines = math.max(1, painter.computeLineMetrics().length);
    _lineHeight = painter.height / lines!;
    width = painter.maxIntrinsicWidth.ceilToDouble() + inset;
    painter.dispose();
  }

  Widget build() {
    if (hint == null) {
      return Text(
        value,
        style: style,
        softWrap: true,
        maxLines: lines,
        overflow: lines == null ? null : TextOverflow.ellipsis,
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
      decoration: BoxDecoration(
        color: style.color!.withAlpha(30),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text.rich(_span, style: style),
    );
  }
}
