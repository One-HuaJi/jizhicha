import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/schedule/schedule_ics.dart';
import 'package:jizhicha/schedule_time.dart';

void main() {
  group('Schedule ICS export', () {
    test('generateScheduleIcs produces valid iCalendar format', () {
      final courses = [
        {
          'name': '高等数学',
          'teacher': '张老师',
          'room': '理科楼901',
          'weeks': '1-2(周)',
          'day': '1', // 周一
          'time': '第一大节 (01,02小节)',
        },
      ];

      final ics = generateScheduleIcs(
        courses: courses,
        term: '2026-2027-1',
        mode: ScheduleTimeMode.springAutumnWinter,
      );

      expect(ics, contains('BEGIN:VCALENDAR'));
      expect(ics, contains('VERSION:2.0'));
      expect(ics, contains('PRODID:-//One-HuaJi//Jizhicha Campus Helper//CN'));
      expect(ics, contains('SUMMARY:高等数学'));
      expect(ics, contains('LOCATION:理科楼901'));
      expect(ics, contains('教师：张老师'));
      expect(ics, contains('第 1 周 (第 1-2 节)'));
      expect(ics, contains('第 2 周 (第 1-2 节)'));
      expect(ics, contains('END:VCALENDAR'));

      // 验证生成了两个 VEVENT（第1周和第2周）
      final eventCount = 'BEGIN:VEVENT'.allMatches(ics).length;
      expect(eventCount, equals(2));
    });

    test('中文星期与数字星期使用指定开学日，非法星期不会误排到周一', () {
      final ics = generateScheduleIcs(
        courses: [
          for (final day in ['周二', '星期五', '周日', '3', '8', '未知'])
            {
              'name': '示例课程',
              'weeks': '1-2(单周)',
              'day': day,
              'time': '第一大节 (01,02小节)',
            },
        ],
        term: '2026-2027-1',
        semesterStart: DateTime(2026, 9, 14),
      );
      final dates = RegExp(r'DTSTART:(\d{8})T').allMatches(ics);
      expect(dates.map((m) => m[1]), ['20260915', '20260918', '20260920', '20260916']);
    });

    test('未知学期不使用其他学期的开学日期', () {
      expect(
        () => generateScheduleIcs(courses: [], term: '未知学期'),
        throwsArgumentError,
      );
    });

    test('generateScheduleIcs handles empty course list gracefully', () {
      final ics = generateScheduleIcs(
        courses: [],
        term: '2026-2027-1',
      );
      expect(ics, contains('BEGIN:VCALENDAR'));
      expect(ics, contains('END:VCALENDAR'));
      expect(ics.contains('BEGIN:VEVENT'), isFalse);
    });
  });
}
