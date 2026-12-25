import 'dart:convert';
import 'dart:math' show Random;

import 'package:crypto/crypto.dart';

import 'teaching_evaluation_plan.dart';

/// 种子与问卷绑定，不依赖名单序号；重新读取或调序不改变这一门课的扣分项。
List<int> distributeTeachingScoreForEntry(
  TeachingEvaluationEntry entry,
  List<int> maxima, {
  required int seed,
}) {
  final bytes = sha256.convert(utf8.encode(jsonEncode([seed, entry.id]))).bytes;
  final entrySeed = bytes.take(4).fold<int>(0, (n, byte) => n * 256 + byte);
  return distributeTeachingScore(maxima, entry.score, seed: entrySeed);
}

/// 按题目原顺序返回整数分数；相同满分表、目标和种子对应同一份结果。
List<int> distributeTeachingScore(
  List<int> maxima,
  int target, {
  required int seed,
}) {
  if (target != 89 && target != 99 && target != 100) {
    throw ArgumentError.value(target, 'target', '仅支持 89、99 或 100 分');
  }
  final tens = <int>[];
  final fives = <int>[];
  final fifteens = <int>[];
  for (var i = 0; i < maxima.length; i++) {
    switch (maxima[i]) {
      case 10:
        tens.add(i);
      case 5:
        fives.add(i);
      case 15:
        fifteens.add(i);
      default:
        throw ArgumentError('第 ${i + 1} 项满分不是 5、10 或 15 分');
    }
  }
  if (tens.length * 10 + fives.length * 5 + fifteens.length * 15 != 100) {
    throw ArgumentError('各项满分之和必须为 100 分');
  }

  // 按权重累计扣分的百分之一，随机起点消除固定舍入偏差。
  // 同权重组内打乱题序，整组扣分与其理论份额相差不足 1 分。
  final scores = List.of(maxima);
  final random = Random(seed);
  var remainder = random.nextInt(100);
  for (final indices in [tens, fives, fifteens]) {
    indices.shuffle(random);
    for (final i in indices) {
      final weighted = remainder + maxima[i] * (100 - target);
      scores[i] -= weighted ~/ 100;
      remainder = weighted % 100;
    }
  }
  return List.unmodifiable(scores);
}
