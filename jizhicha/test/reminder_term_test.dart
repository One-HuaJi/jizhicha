import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/academic_calendar.dart';
import 'package:jizhicha/app_settings.dart';
import 'package:jizhicha/schedule/schedule_week.dart';
import 'package:jizhicha/widget_schedule_store.dart';

void main() {
  const fall = '2026-2027-1';
  const spring = '2025-2026-2';
  const current = '2026-09-07';
  const course = {'day': '周一', 'time': '（03小节）', 'name': '已读课程'};
  const html = '''
    <table id="timetable"><tr><th>节次</th></tr>
      <tr><td>（01小节）</td>
        <td><div class="kbcontent">新课程<br><font title="周次(节次)">1-16周</font></div></td>
        <td></td><td></td><td></td><td></td><td></td><td></td>
      </tr>
    </table>''';
  final reads = <String>[];
  setUp(reads.clear);

  Future<Map<String, dynamic>?> payload(
    DateTime now, {
    List<String> terms = const [spring, fall],
    String start = current,
    String? loadedTerm,
    String? cachedHtml = html,
  }) => WidgetScheduleStore.currentPayload(
    terms: terms,
    settings: AppSettings(semesterStartDate: start, currentWeek: 17),
    now: now,
    loadedTerm: loadedTerm,
    loadedCourses: loadedTerm == null ? null : const [course],
    loadHtml: (term) async {
      reads.add(term);
      return cachedHtml;
    },
  );

  test('历史缓存先写入，首页和提醒仍按学期顺序选择，未知学期仅可浏览', () {
    const cached = [spring, 'old', spring, fall, 'unknown'];
    expect(AcademicCalendar.cachedTerms(cached), [
      fall,
      spring,
      'unknown',
      'old',
    ]);
    expect(
      AcademicCalendar.startedTerms(
        cached,
        now: DateTime(2026, 9, 6, 23, 59),
        semesterStart: current,
      ),
      [spring],
    );
    expect(
      AcademicCalendar.startedTerms(
        cached,
        now: DateTime(2026, 9, 7),
        semesterStart: current,
      ),
      [fall, spring],
    );
  });

  test('手动浏览旧课表不改变提醒，旧学期不套用新开学日', () async {
    final data = await payload(DateTime(2026, 9, 14), loadedTerm: spring);
    expect(reads, [fall]);
    expect(data!['week'], 2);
    expect(data['semesterStartDate'], current);
    expect((data['courses'] as List).single['name'], '新课程');
    expect(await payload(DateTime(2026, 9, 14), terms: [spring]), isNull);
    expect(reads, [fall]);
  });

  test('新学期未开学时春季课表和提醒按同一周一计算，首周切换与设置联动', () async {
    final now = DateTime(2026, 3, 9);
    final week = ScheduleWeekSelection()
      ..refresh(
        term: spring,
        semesterStart: current,
        now: now,
        fallbackWeek: 9,
      );
    final data = await payload(now);
    expect(week.isHistorical, isFalse);
    expect(week.currentWeek, 3);
    expect(data!['semesterStartDate'], '2026-02-23');
    expect(data['week'], week.currentWeek);
    expect(reads, [spring]);
    expect(await payload(DateTime(2026, 9, 7), start: '2026-09-14'), isNull);
    final first = await payload(DateTime(2026, 9, 14), start: '2026-09-14');
    expect(first!['semesterStartDate'], '2026-09-14');
    expect(first['week'], 1);
    expect(reads, [spring, fall]);
  });

  test('已解析的同学期可复用，不跨期复用，也不使用手动浏览周次', () async {
    final data = await payload(DateTime(2027, 1, 24), loadedTerm: fall);
    expect(reads, isEmpty);
    expect((data!['courses'] as List).single['name'], '已读课程');
    expect(data['week'], 20);
    expect(await payload(DateTime(2027, 1, 25), loadedTerm: fall), isNull);
    expect(reads, isEmpty);
  });

  test('未开学、无缓存、未知学期、无有效日期均不排课前提醒', () async {
    final now = DateTime(2026, 9, 15);
    expect(await payload(DateTime(2026, 9, 6), terms: [fall]), isNull);
    expect(await payload(now, terms: []), isNull);
    expect(await payload(now, terms: ['unknown']), isNull);
    expect(await payload(now, start: '2026-09-08'), isNull);
    expect(reads, isEmpty);
  });

  test('当前学期文件缺失或损坏时不退回上学期提醒', () async {
    for (final raw in [null, '', '<html>无课程</html>']) {
      expect(await payload(DateTime(2026, 9, 14), cachedHtml: raw), isNull);
    }
    expect(reads, [fall, fall, fall]);
  });
}
