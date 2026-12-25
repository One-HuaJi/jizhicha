import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/teaching_evaluation_plan.dart';

void main() {
  const first = TeachingSurvey(id: 'q1', teacher: '教师甲', course: '课程一');
  const next = TeachingSurvey(id: 'q2', teacher: '教师甲', course: '课程二');
  const finished = TeachingSurvey(
    id: 'q3',
    teacher: '教师乙',
    course: '课程三',
    completed: true,
  );
  const surveys = [first, next, finished];

  test('同一教师不同问卷独立评分，预览按平台顺序且不含已完成问卷', () {
    final plan = TeachingEvaluationPlan(surveys, remainingExcellent: 2);
    expect(plan.pending, [first, next]);
    expect(plan.entries.map((e) => e.score), [89, 89]);
    expect(plan.setExcellent(next.id, true), isTrue);
    expect(plan.scoreFor(first.id), 89);
    expect(plan.entries.last.toJson(), {
      'id': 'q2',
      'score': 100,
      'fullScoreReason': '该教师尽职尽责，完全符合满分',
      'comment': '-',
    });
    expect(plan.entries.first.fullScoreReason, isEmpty);
    expect(plan.entries.first.comment, '-');
  });

  test('名额用尽仍可改分，99 不保留满分理由，取消后恢复名额', () {
    final plan = TeachingEvaluationPlan(surveys, remainingExcellent: 1);
    expect(plan.availableExcellent, 1);
    expect(plan.canSelectExcellent, isTrue);
    expect(plan.setExcellent(first.id, true), isTrue);
    final preview = plan.entries;
    expect(plan.setExcellent(first.id, true, score: 99), isTrue);
    expect(plan.entries.first.fullScoreReason, isEmpty);
    expect(plan.entries.first.comment, '-');
    expect(plan.scoreFor(first.id), 99);
    expect(preview.first.score, 100);
    expect(plan.excellentCount, 1);
    expect(plan.availableExcellent, 0);
    expect(plan.canSelectExcellent, isFalse);
    expect(plan.setExcellent(next.id, true), isFalse);
    expect(plan.scoreFor(next.id), 89);
    expect(plan.setExcellent(first.id, false), isTrue);
    expect(plan.scoreFor(first.id), 89);
    expect(plan.availableExcellent, 1);
    expect(plan.setExcellent(next.id, true, score: 99), isTrue);
    expect(plan.scoreFor(next.id), 99);
  });

  test('未知名额和零名额都不擅自选优秀，保留两种状态的区别', () {
    for (final quota in [null, 0]) {
      final plan = TeachingEvaluationPlan(surveys, remainingExcellent: quota);
      expect(plan.availableExcellent, quota);
      expect(plan.canSelectExcellent, isFalse);
      expect(plan.setExcellent(first.id, true), isFalse);
      expect(plan.entries.map((e) => e.score), [89, 89]);
    }
    expect(
      () => TeachingEvaluationPlan(surveys, remainingExcellent: -1),
      throwsRangeError,
    );
  });

  test('非法分数、已完成和未知编号都不会修改待评计划', () {
    final plan = TeachingEvaluationPlan(surveys, remainingExcellent: 1);
    expect(plan.setExcellent(finished.id, true), isFalse);
    expect(plan.setExcellent('unknown', true), isFalse);
    expect(() => plan.scoreFor(finished.id), throwsArgumentError);
    expect(plan.setExcellent(next.id, true, score: 98), isFalse);
    expect(plan.excellentCount, 0);
    expect(plan.setExcellent(next.id, true), isTrue);
    expect(plan.setExcellent(next.id, true, score: 101), isFalse);
    expect(plan.scoreFor(next.id), 100);
  });

  test('重复问卷只计一次，较旧的待评状态不能覆盖已完成状态', () {
    const stale = TeachingSurvey(id: 'q3', teacher: '教师乙', course: '课程三');
    for (final rows in [
      [first, stale, first, finished],
      [first, finished, first, stale],
    ]) {
      final plan = TeachingEvaluationPlan(rows, remainingExcellent: 2);
      expect(plan.pending, [first]);
      expect(plan.setExcellent(first.id, true), isTrue);
      expect(plan.canSelectExcellent, isFalse);
      expect(plan.excellentCount, 1);
      expect(plan.availableExcellent, 1);
    }
    final empty = TeachingEvaluationPlan([finished], remainingExcellent: 2);
    expect(empty.entries, isEmpty);
    expect(empty.canSelectExcellent, isFalse);
  });

  test('缺少问卷编号或编号冲突时拒绝创建计划', () {
    const invalid = TeachingSurvey(id: ' ', teacher: '教师乙', course: '课程四');
    const conflict = TeachingSurvey(id: 'q1', teacher: '教师乙', course: '课程一');
    expect(() => TeachingEvaluationPlan([invalid]), throwsArgumentError);
    expect(
      () => TeachingEvaluationPlan([first, conflict]),
      throwsArgumentError,
    );
  });

  test('已完成记录也不能掩盖复用编号的其他教师或课程', () {
    const other = TeachingSurvey(id: 'q3', teacher: '教师甲', course: '课程三');
    for (final rows in [
      [other, finished],
      [finished, other],
    ]) {
      expect(() => TeachingEvaluationPlan(rows), throwsArgumentError);
    }
  });

  group('评价文字', () {
    late TeachingEvaluationPlan plan;
    setUp(() {
      plan = TeachingEvaluationPlan(surveys, remainingExcellent: 2)
        ..setExcellent(first.id, true)
        ..setExcellent(next.id, true);
    });

    test('批量更新不覆盖单独定制，旧预览保持不变且计划间隔离', () {
      final initial = plan.entries;
      plan.updateReview(first.id, comment: '答疑很及时');
      plan.updateReview(next.id, fullScoreReason: '案例很有启发');
      plan.updateDefaults(fullScoreReason: '讲解清楚', comment: '学到了实用方法');
      expect(plan.defaultFullScoreReason, '讲解清楚');
      expect(plan.defaultComment, '学到了实用方法');
      expect(plan.entries.map((e) => e.fullScoreReason), ['讲解清楚', '案例很有启发']);
      expect(plan.entries.map((e) => e.comment), ['答疑很及时', '学到了实用方法']);
      expect(plan.hasCustomReview(first.id), isTrue);
      expect(plan.hasCustomReview(next.id), isTrue);
      expect(initial.first.comment, '-');
      expect(initial.last.fullScoreReason, '该教师尽职尽责，完全符合满分');
      final fresh = TeachingEvaluationPlan(surveys);
      expect(fresh.defaultComment, '-');
      expect(fresh.defaultFullScoreReason, '该教师尽职尽责，完全符合满分');
      expect(fresh.hasCustomReview(first.id), isFalse);
    });

    test('写回默认值只恢复对应字段跟随，重置恢复整条且不改变分数', () {
      plan.updateReview(first.id, fullScoreReason: '课堂气氛好', comment: '答疑很及时');
      plan.updateReview(first.id, comment: plan.defaultComment);
      plan.updateDefaults(comment: '感谢老师');
      expect(plan.entryFor(first.id).comment, '感谢老师');
      expect(plan.entryFor(first.id).fullScoreReason, '课堂气氛好');
      plan.updateReview(first.id, fullScoreReason: plan.defaultFullScoreReason);
      expect(plan.hasCustomReview(first.id), isFalse);
      plan.updateDefaults(fullScoreReason: '课程准备充分');
      expect(plan.entryFor(first.id).fullScoreReason, '课程准备充分');
      plan.updateReview(first.id, fullScoreReason: '举例生动', comment: '实践内容丰富');
      plan.resetReview(first.id);
      expect(plan.hasCustomReview(first.id), isFalse);
      expect(plan.entryFor(first.id).comment, '感谢老师');
      expect(plan.entryFor(first.id).fullScoreReason, '课程准备充分');
      expect(plan.entryFor(first.id).score, 100);
    });

    test('99 和 89 隐藏满分理由，恢复满分后沿用单独定制', () {
      plan.updateReview(first.id, fullScoreReason: '备课充分');
      plan.updateReview(first.id, comment: '课程节奏合适');
      for (final score in [99, 89]) {
        plan.setExcellent(first.id, score == 99, score: 99);
        final entry = plan.entryFor(first.id);
        expect(entry.score, score);
        expect(entry.comment, '课程节奏合适');
        expect(entry.fullScoreReason, isEmpty);
        expect(entry.toJson()['fullScoreReason'], isEmpty);
      }
      plan.updateDefaults(fullScoreReason: '讲解清楚');
      plan.setExcellent(first.id, true);
      expect(plan.entryFor(first.id).fullScoreReason, '备课充分');
      expect(plan.entryFor(next.id).fullScoreReason, '讲解清楚');
    });

    test('末尾评价按用户感知字符计数，组合字符和表情均可写满 300 字', () {
      final text = '👨‍👩‍👧‍👦e\u0301' * 150;
      plan.updateDefaults(comment: text);
      expect(plan.entryFor(first.id).comment, text);
      plan.updateReview(first.id, comment: '👍🏽' * 300);
      expect(plan.entryFor(first.id).comment, '👍🏽' * 300);
      expect(() => plan.updateDefaults(comment: '$text字'), throwsArgumentError);
      expect(
        () => plan.updateReview(first.id, comment: '$text字'),
        throwsArgumentError,
      );
    });

    test('拒绝空白、越界与非待评编号，两项同时修改不会部分生效', () {
      plan.updateReview(first.id, fullScoreReason: '备课充分', comment: '条理清晰');
      final before = plan.entryFor(first.id).toJson();
      for (final (reason, comment) in [
        ('', '新的评价'),
        (' \n\t　', '新的评价'),
        ('新的理由', ''),
        ('新的理由', '　 \n'),
        ('新的理由', '字' * 301),
      ]) {
        expect(
          () => plan.updateDefaults(fullScoreReason: reason, comment: comment),
          throwsArgumentError,
        );
        expect(
          () => plan.updateReview(
            first.id,
            fullScoreReason: reason,
            comment: comment,
          ),
          throwsArgumentError,
        );
        expect(plan.defaultFullScoreReason, '该教师尽职尽责，完全符合满分');
        expect(plan.defaultComment, '-');
        expect(plan.entryFor(first.id).toJson(), before);
      }
      for (final id in [finished.id, 'unknown']) {
        expect(() => plan.entryFor(id), throwsArgumentError);
        expect(
          () => plan.updateReview(id, comment: '新评语'),
          throwsArgumentError,
        );
        expect(() => plan.resetReview(id), throwsArgumentError);
        expect(plan.hasCustomReview(id), isFalse);
      }
    });
  });
}
