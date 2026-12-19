import '../academic_calendar.dart';

/// 日历周与正在浏览的周次分开。浏览选择只在课表页存活期间有效。
class ScheduleWeekSelection {
  static const _total = AcademicCalendar.weeksPerAcademicYear;
  String? _term;
  DateTime? _tableStart;
  int? _relativeWeek;
  int _viewedWeek = 1;

  DateTime? get tableStart => _tableStart;
  int get viewedWeek => _viewedWeek;
  bool get isHistorical =>
      _term != null &&
      _term != AcademicCalendar.latestTerm &&
      _relativeWeek == null;
  bool get beforeSemester => _relativeWeek == 0;
  bool get semesterEnded => _relativeWeek == _total + 1;
  int? get currentWeek =>
      beforeSemester || semesterEnded ? null : _relativeWeek;

  void select(int week) {
    _viewedWeek = week.clamp(1, _total);
  }

  /// 同一学期、同一教学周内保留手动选择。日历跨周、修改开学日或切换学期
  /// 才重新定位。周日仍属于本周，是否有课不会影响周次。
  bool refresh({
    required String term,
    required String semesterStart,
    required DateTime now,
    required int fallbackWeek,
  }) {
    final latest = term == AcademicCalendar.latestTerm;
    final start = AcademicCalendar.startMondayFor(
      term,
      semesterStart: semesterStart,
    );
    // 学期外只有「未开学」与「已结束」两种状态。假期跨周不打断浏览。
    final week = start == null
        ? null
        : AcademicCalendar.weekNumberFor(start, now);
    final inSession = week != null && week >= 1 && week <= _total;
    final relativeWeek = latest || inSession
        ? week?.clamp(0, _total + 1)
        : null;
    if (_term == term &&
        _tableStart == start &&
        _relativeWeek == relativeWeek) {
      return false;
    }
    _term = term;
    _tableStart = start;
    _relativeWeek = relativeWeek;
    select(relativeWeek ?? (latest ? fallbackWeek : 1));
    return true;
  }
}
