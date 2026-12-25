import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/teaching_evaluation_plan.dart';
import 'package:jizhicha/teaching_rubric.dart';

void main() {
  int sum(Iterable<int> values) => values.fold(0, (a, b) => a + b);

  test('同一问卷调序后扣分位置不变，不同问卷不共用一套扣分位置', () {
    final rows = List.generate(
      19,
      (i) => TeachingSurvey(id: 'q$i', teacher: '教师甲', course: '课程$i'),
    );
    final maxima = [...List.filled(5, 10), ...List.filled(10, 5)];
    Map<String, List<int>> scores(Iterable<TeachingSurvey> rows, int seed) => {
      for (final entry in TeachingEvaluationPlan(rows).entries)
        entry.id: distributeTeachingScoreForEntry(entry, maxima, seed: seed),
    };
    final first = scores(rows, 357);
    expect(scores(rows.reversed, 357), first);
    expect(
      first.values.map((items) => items.join(',')).toSet().length,
      greaterThan(1),
    );
    expect(scores(rows, 358), isNot(equals(first)));
    expect(first.values.map(sum), everyElement(89));
  });

  test('10 × 10：89 分只扣一次 2 分，99 分只扣一次 1 分', () {
    final maxima = List.filled(10, 10);
    for (final seed in [0, 1, 20, 311, 7318]) {
      expect(
        distributeTeachingScore(maxima, 89, seed: seed),
        unorderedEquals([8, ...List.filled(9, 9)]),
      );
      expect(
        distributeTeachingScore(maxima, 99, seed: seed),
        unorderedEquals([9, ...List.filled(9, 10)]),
      );
      expect(distributeTeachingScore(maxima, 100, seed: seed), maxima);
    }
  });

  test('12 × 5 + 4 × 10：等权重均匀分摊，保留原题序及输入', () {
    final maxima = [
      for (var i = 0; i < 4; i++) ...[5, 5, 10, 5],
    ];
    final original = List.of(maxima);
    final observed = <int>{};
    for (var seed = 0; seed < 128; seed++) {
      final scores = distributeTeachingScore(maxima, 89, seed: seed);
      final loss = [for (var i = 0; i < 16; i++) original[i] - scores[i]];
      final tenLoss = sum([for (var i = 2; i < 16; i += 4) loss[i]]);
      observed.add(tenLoss);
      expect(tenLoss, inInclusiveRange(4, 5));
      expect(sum(loss), 11);
      expect(loss.where((v) => v == 0).length, inInclusiveRange(5, 6));
    }
    expect(observed, {4, 5});
    expect(maxima, original);
  });

  test('15 项混排：同一随机种子可复现，换种子可覆盖每个题位', () {
    final maxima = [
      for (var i = 0; i < 5; i++) ...[5, 10, 5],
    ];
    final lossCount = List.filled(15, 0);
    final patterns = <String>{};
    for (var seed = 0; seed < 1000; seed++) {
      final scores = distributeTeachingScore(maxima, 99, seed: seed);
      expect(scores, distributeTeachingScore(maxima, 99, seed: seed));
      final index = scores.indexWhere((score) => score == 9 || score == 4);
      lossCount[index]++;
      patterns.add(distributeTeachingScore(maxima, 89, seed: seed).join(','));
    }
    expect(lossCount, everyElement(isPositive));
    final tens = sum([for (var i = 1; i < 15; i += 3) lossCount[i]]);
    expect(tens, inInclusiveRange(425, 575));
    expect(patterns.length, greaterThan(100));
  });

  test('所有 11 种有效题型组合均精确达标：5 分题最多扣 1，10 分题最多扣 2', () {
    for (var tens = 0; tens <= 10; tens++) {
      final maxima = [
        ...List.filled(tens, 10),
        ...List.filled(20 - 2 * tens, 5),
      ];
      for (final target in [89, 99, 100]) {
        for (var seed = 0; seed < 64; seed++) {
          final scores = distributeTeachingScore(maxima, target, seed: seed);
          expect(scores.length, maxima.length);
          expect(sum(scores), target);
          expect(
            scores.take(tens),
            everyElement(inInclusiveRange(8, target == 89 ? 9 : 10)),
          );
          expect(scores.skip(tens), everyElement(inInclusiveRange(4, 5)));
          final tensLoss = 10 * tens - sum(scores.take(tens));
          expect(
            (tensLoss * 100 - (100 - target) * tens * 10).abs(),
            lessThan(100),
          );
        }
      }
    }
  });

  test('拒绝未知权重、非法满分总和和其他目标分，满分时同样校验', () {
    for (final maxima in [
      <int>[],
      List.filled(9, 10),
      List.filled(11, 10),
      List.filled(25, 4),
      [...List.filled(10, 10), 0],
      [...List.filled(9, 10), 4, 6],
      [...List.filled(11, 10), -10],
    ]) {
      for (final target in [89, 99, 100]) {
        expect(
          () => distributeTeachingScore(maxima, target, seed: 1),
          throwsArgumentError,
        );
      }
    }
    for (final target in [-1, 0, 88, 90, 98, 101]) {
      expect(
        () => distributeTeachingScore(List.filled(10, 10), target, seed: 1),
        throwsArgumentError,
      );
    }
  });
}
