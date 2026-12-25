import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/teaching_evaluation_plan.dart';
import 'package:jizhicha/teaching_local_run.dart';
import 'package:jizhicha/theme.dart';

const _roster = [
  TeachingSurvey(id: 'a', teacher: '教师甲', course: '课程一'),
  TeachingSurvey(id: 'b', teacher: '教师乙', course: '课程二'),
  TeachingSurvey(id: 'c', teacher: '教师甲', course: '课程三'),
];

TeachingEvaluationPlan _plan(Iterable<TeachingSurvey> roster) =>
    TeachingEvaluationPlan(roster, remainingExcellent: 2)
      ..setExcellent('b', true, score: 99)
      ..setExcellent('c', true)
      ..updateReview('c', fullScoreReason: '推导清晰', comment: '课堂生动');

void main() {
  test('按手选等级分组，混合分项核对到每门课，调序后扣分不变且快照不可修改', () {
    final plan = _plan(_roster);
    final run = TeachingLocalRun.execute(plan, seed: 91);
    expect(run.total, 3);
    expect(run.itemCount, 14);
    expect(run.excellentCount, 2);
    expect(run.goodCount, 1);
    expect(run.rows.map((r) => r.entry.id), ['b', 'c', 'a']);
    expect(run.rows.map((r) => r.entry.score), [99, 100, 89]);
    expect(teachingSampleMaxima.take(4), [10, 5, 10, 5]);
    final reversed = TeachingLocalRun.execute(
      _plan(_roster.reversed),
      seed: 91,
    );
    for (final result in run.rows) {
      expect(result.scores, hasLength(14));
      expect(result.scores.reduce((a, b) => a + b), result.entry.score);
      for (final (i, value) in result.scores.indexed) {
        final max = teachingSampleMaxima[i];
        expect(max - value, inInclusiveRange(0, max == 5 ? 1 : 2));
      }
      expect(
        reversed.rows.singleWhere((r) => r.entry.id == result.entry.id).scores,
        result.scores,
      );
    }
    plan.setExcellent('c', false);
    plan.updateReview('c', comment: '改后评语');
    expect(run.rows[1].entry.comment, '课堂生动');
    expect(run.rows[1].entry.score, 100);
    expect(() => run.rows.clear(), throwsUnsupportedError);
    expect(() => run.rows.first.scores[0] = 0, throwsUnsupportedError);
  });

  test('人数与名额按传入的方案执行，含零名额和满额', () {
    for (final (count, quota) in [(1, 0), (1, 1), (4, 3), (19, 6), (23, 8)]) {
      final rows = List.generate(
        count,
        (i) => TeachingSurvey(id: 'q$i', teacher: '教师', course: '课程$i'),
      );
      final plan = TeachingEvaluationPlan(rows, remainingExcellent: quota);
      for (final row in rows.take(quota)) {
        plan.setExcellent(row.id, true);
      }
      final run = TeachingLocalRun.execute(plan, seed: 2);
      expect(run.excellentCount, quota);
      expect(run.goodCount, count - quota);
      expect(run.total, count);
    }
  });

  test('空名单、缺少名额、未选满或无效课程不能生成结果', () {
    for (final plan in [
      TeachingEvaluationPlan([], remainingExcellent: 0),
      TeachingEvaluationPlan(_roster),
      TeachingEvaluationPlan(_roster, remainingExcellent: 1),
      TeachingEvaluationPlan([
        const TeachingSurvey(id: 'x', teacher: ' ', course: '课程'),
      ], remainingExcellent: 0),
    ]) {
      expect(() => TeachingLocalRun.execute(plan, seed: 1), throwsStateError);
    }
  });

  testWidgets('窄屏大字逐门展开、查看理由和末项，99 分不显示满分理由', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
    final run = TeachingLocalRun.execute(_plan(_roster), seed: 12);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: TeachingLocalRunPage(run: run),
      ),
    );
    expect(find.text('本地运行结果'), findsOneWidget);
    expect(find.text('优秀 2 · 良好 1'), findsOneWidget);
    expect(find.textContaining('模拟细则'), findsOneWidget);
    await tester.tap(find.text('课程二'));
    await tester.pumpAndSettle();
    expect(find.text('末尾评价：-'), findsOneWidget);
    expect(find.textContaining('满分理由'), findsNothing);
    await tester.tap(find.text('课程二'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('课程三'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('课程三'));
    await tester.pumpAndSettle();
    expect(find.text('满分理由：推导清晰'), findsOneWidget);
    expect(find.text('末尾评价：课堂生动'), findsOneWidget);
    await tester.ensureVisible(find.text('14. 资源分享'));
    await tester.pumpAndSettle();
    expect(find.text('14. 资源分享').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
