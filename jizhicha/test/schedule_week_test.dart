import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/academic_calendar.dart';
import 'package:jizhicha/schedule/schedule_week.dart';

void main() {
  late ScheduleWeekSelection selection;
  setUp(() => selection = ScheduleWeekSelection());

  void refresh(
    DateTime now, {
    String term = AcademicCalendar.latestTerm,
    String start = '2026-09-07',
    int savedWeek = 1,
  }) {
    selection.refresh(
      term: term,
      semesterStart: start,
      now: now,
      fallbackWeek: savedWeek,
    );
  }

  test('开学前一晚不算第一周，开学日按日历日期计算', () {
    final start = DateTime(2026, 9, 7, 12);
    expect(
      AcademicCalendar.weekNumberFor(start, DateTime(2026, 9, 6, 23, 59)),
      0,
    );
    expect(AcademicCalendar.weekNumberFor(start, DateTime(2026, 9, 7)), 1);
    expect(AcademicCalendar.weekNumberFor(start, DateTime(2026, 9, 14)), 2);
  });

  test('打开时忽略旧周次，周日仍显示当周，周一零点才换周', () {
    refresh(DateTime(2026, 12, 12, 16), savedWeek: 3);
    expect(selection.currentWeek, 14);
    expect(selection.viewedWeek, 14);
    refresh(DateTime(2026, 12, 13, 23, 59));
    expect(selection.viewedWeek, 14);
    refresh(DateTime(2026, 12, 14));
    expect(selection.currentWeek, 15);
    expect(selection.viewedWeek, 15);
  });

  test('同周恢复、刷新设置不打断手动查看，能够回到本周', () {
    refresh(DateTime(2026, 9, 14));
    selection.select(16);
    refresh(DateTime(2026, 9, 20), savedWeek: 7);
    expect(selection.viewedWeek, 16);
    expect(selection.currentWeek, 2);
    selection.select(selection.currentWeek!);
    expect(selection.viewedWeek, 2);
  });

  test('跨周恢复、校正设备日期、改开学日均重新定位', () {
    refresh(DateTime(2026, 9, 13));
    selection.select(20);
    refresh(DateTime(2026, 9, 28));
    expect(selection.viewedWeek, 4);
    refresh(DateTime(2026, 9, 20));
    expect(selection.viewedWeek, 2);
    selection.select(9);
    refresh(DateTime(2026, 9, 20), start: '2026-09-14');
    expect(selection.viewedWeek, 1);
    expect(selection.tableStart, DateTime(2026, 9, 14));
  });

  test('未开学、最后一天、已结束都有合法的浏览周次，假期不强制跳周', () {
    refresh(DateTime(2026, 9, 6, 23, 59), savedWeek: 19);
    expect(selection.beforeSemester, isTrue);
    expect(selection.currentWeek, isNull);
    expect(selection.viewedWeek, 1);
    selection.select(9);
    refresh(DateTime(2026, 9, 7));
    expect(selection.currentWeek, 1);
    expect(selection.viewedWeek, 1);
    refresh(DateTime(2027, 1, 24, 23, 59));
    expect(selection.currentWeek, 20);
    refresh(DateTime(2027, 1, 25));
    expect(selection.currentWeek, isNull);
    expect(selection.semesterEnded, isTrue);
    expect(selection.viewedWeek, 20);
    selection.select(6);
    refresh(DateTime(2027, 2, 7));
    expect(selection.viewedWeek, 6);
  });

  test('历史学期使用该学期首周周一，跨周与修改本学期日期均不改变历史浏览', () {
    const history = '2025-2026-2';
    refresh(DateTime(2026, 9, 21));
    refresh(DateTime(2026, 9, 21), term: history);
    expect(selection.isHistorical, isTrue);
    expect(selection.tableStart, DateTime(2026, 2, 23));
    expect(selection.currentWeek, isNull);
    selection.select(18);
    refresh(DateTime(2026, 10, 8), term: history, start: '2026-09-14');
    expect(selection.viewedWeek, 18);
    refresh(DateTime(2026, 10, 8), term: 'unknown');
    expect(selection.tableStart, isNull);
    expect(selection.currentWeek, isNull);
    refresh(DateTime(2026, 10, 8));
    expect(selection.viewedWeek, 5);
    expect(selection.currentWeek, 5);
  });

  test('无效日期、非周一和越界缓存不会产生错误的本周或越界下拉项', () {
    for (final text in ['bad', '2026-02-30', '2026-09-08', '2026-9-7']) {
      expect(AcademicCalendar.parseSemesterStart(text), isNull, reason: text);
    }
    refresh(DateTime(2026, 9, 15), start: 'bad', savedWeek: 93);
    expect(selection.currentWeek, isNull);
    expect(selection.tableStart, isNull);
    expect(selection.viewedWeek, 20);
    selection.select(-2);
    expect(selection.viewedWeek, 1);
  });
}
