// ==================== 学年日期（作者手动维护） ====================
/// 教务系统的学年选项和开课日期由作者手动维护，不从校园网额外探测。
///
/// 每个学期按 20 周显示周次；如果学校调整开课日期，只需要修改这里，
/// 不需要改动课表页面的查询逻辑。当前日期由 DateTime.now() 在本机读取。
class AcademicCalendar {
  AcademicCalendar._();

  static const int weeksPerAcademicYear = 20;

  // 新学年发布后，作者手动把最新学期放在第一项并更新 latestTerm。
  static const String latestTerm = '2026-2027-1';
  static final DateTime latestTermQueryDate = DateTime(2026, 9, 1);

  static const List<String> terms = [
    latestTerm,
    '2025-2026-2',
    '2025-2026-1',
    '2024-2025-2',
    '2024-2025-1',
    '2023-2024-2',
    '2023-2024-1',
  ];

  // 当前学期由用户设置的开学日期校准。历史学期表头使用下方日期所在周的周一。
  static final Map<String, DateTime> termStartDates = {
    '2026-2027-1': DateTime(2026, 9, 7),
    '2025-2026-2': DateTime(2026, 3, 1),
    '2025-2026-1': DateTime(2025, 9, 1),
    '2024-2025-2': DateTime(2025, 3, 1),
    '2024-2025-1': DateTime(2024, 9, 1),
    '2023-2024-2': DateTime(2024, 3, 1),
    '2023-2024-1': DateTime(2023, 9, 1),
  };

  static bool isBeforeLatestTermQueryDate(DateTime now) =>
      now.isBefore(latestTermQueryDate);

  /// 设置里的开学日必须是第一周周一。tryParse 会把 2 月 31 日滚到 3 月，
  /// 所以还需核对原始年月日，避免悄悄错开一周。
  static DateTime? parseSemesterStart(String value) {
    final date = DateTime.tryParse(value);
    if (date == null ||
        date.year < 2000 ||
        date.year > 2100 ||
        date.weekday != DateTime.monday ||
        date.toIso8601String().substring(0, 10) != value) {
      return null;
    }
    return date;
  }

  static List<String> cachedTerms(Iterable<String> available) {
    final cached = available.toSet();
    final unknown = cached.difference(terms.toSet()).toList()
      ..sort((a, b) => b.compareTo(a));
    return [...terms.where(cached.contains), ...unknown];
  }

  // 只有当前学期使用个人校准；历史课表和课前提醒均以校历所在周的周一为起点。
  static DateTime? startMondayFor(
    String term, {
    required String semesterStart,
  }) {
    if (term == latestTerm) return parseSemesterStart(semesterStart);
    final date = termStartDates[term];
    if (date == null) return null;
    return DateTime(date.year, date.month, date.day - date.weekday + 1);
  }

  static List<String> startedTerms(
    Iterable<String> available, {
    required DateTime now,
    required String semesterStart,
  }) {
    final cached = available.toSet();
    return terms
        .where((term) {
          if (!cached.contains(term)) return false;
          final start = startMondayFor(term, semesterStart: semesterStart);
          return start != null && weekNumberFor(start, now) > 0;
        })
        .toList(growable: false);
  }

  /// 计算 [now] 落在第几周；第一周从 [start] 当天（周一）算起。
  /// [now] 早于开学日期时返回 0，表示「还没开学」。
  static int weekNumberFor(DateTime start, DateTime now) {
    // 只比较设备上的年月日。按经过的小时数除以 24 会把开学前一晚
    // 算成第 1 周，在有夏令时的时区还可能晚一小时才切到下周。
    final today = DateTime.utc(now.year, now.month, now.day);
    final firstDay = DateTime.utc(start.year, start.month, start.day);
    final days = today.difference(firstDay).inDays;
    if (days < 0) return 0;
    return (days ~/ 7) + 1;
  }

  /// 返回已经开始的、按学期列表顺序排列的第一个学期。
  ///
  /// [latestTerm] 可能会在新学期开始前提前写入配置；成绩快速同步不能在
  /// 这个时间点查询一个尚未开放的学期，否则会漏掉当前仍在展示成绩的学期。
  static String get latestAvailableTerm {
    final now = DateTime.now();
    for (final term in terms) {
      final start = termStartDates[term];
      if (start == null || !start.isAfter(now)) return term;
    }
    return terms.first;
  }
}
