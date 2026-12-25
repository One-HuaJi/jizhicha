import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/teaching_evaluation_page.dart';
import 'package:jizhicha/teaching_plan_store.dart';
import 'package:jizhicha/teaching_rubric.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    '读名单、保存、恢复、锁定模拟等级、逐项配分、回读与重复执行',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final store = TeachingPlanStore(studentId: 'sample', term: 'term');
      final roster = List.generate(
        19,
        (i) => {'teacher': '教师 ${i % 18}', 'course': '课程 ${i % 15}'},
      );
      // 先按原始名单生成独立问卷，不能用恢复后的答卷反推题目或校验编号。
      final forms = <String, List<int>>{};
      for (final (i, row) in roster.indexed) {
        final id = jsonEncode([
          row['course'],
          row['teacher'],
        ]).replaceAll(' ', '');
        final tens = 1 + i % 9;
        forms[id] = List.unmodifiable([
          ...List.filled(tens, 10),
          ...List.filled(20 - 2 * tens, 5),
        ]);
      }
      expect(forms, hasLength(19));
      final questionnaire = {
        'excellent': 6,
        'rows': [
          for (final form in forms.entries)
            {'id': form.key, 'maxima': form.value},
        ],
      };
      String page(List<Object> rows) =>
          jsonEncode({'total': 19, 'excellent': 6, 'rows': rows});
      final plan = parseTeachingRoster(page(roster))!;
      expect(plan.pending.map((e) => e.id), orderedEquals(forms.keys));
      for (var i = 0; i < 6; i++) {
        expect(
          plan.setExcellent(plan.pending[i].id, true, score: i < 4 ? 100 : 99),
          isTrue,
        );
      }
      plan.updateReview(
        plan.pending.first.id,
        fullScoreReason: '讲解清楚',
        comment: '内容生动',
      );
      await store.save(plan, seed: 357);
      final restored = parseTeachingRoster(page(roster.reversed.toList()))!;
      final seed = await store.restore(restored);
      expect(seed, 357);
      expect(
        restored.pending.map((e) => e.id),
        orderedEquals(forms.keys.toList().reversed),
      );
      final rows = <Map<String, Object>>[];
      for (final item in restored.entries) {
        final maxima = forms[item.id]!;
        expect(item.toJson(), plan.entryFor(item.id).toJson());
        final scores = distributeTeachingScoreForEntry(
          item,
          maxima,
          seed: seed!,
        );
        expect(
          scores,
          distributeTeachingScoreForEntry(
            plan.entryFor(item.id),
            maxima,
            seed: 357,
          ),
        );
        expect(scores.reduce((a, b) => a + b), item.score);
        for (var i = 0; i < scores.length; i++) {
          expect(maxima[i] - scores[i], inInclusiveRange(0, 2));
        }
        rows.add({...item.toJson(), 'maxima': maxima, 'scores': scores});
      }
      final process = await Process.start('node', [
        'tool/teaching_simulator.cjs',
      ]);
      final output = process.stdout.transform(utf8.decoder).join();
      final errors = process.stderr.drain<void>();
      process.stdin.add(
        utf8.encode(
          jsonEncode({
            'questionnaire': questionnaire,
            'plan': {'excellent': restored.remainingExcellent, 'rows': rows},
          }),
        ),
      );
      await process.stdin.close();
      await errors;
      final result = jsonDecode(await output);
      expect(await process.exitCode, 0, reason: result.toString());
      expect(result, {
        'ok': true,
        'total': 19,
        'excellent': 6,
        'good': 13,
        'fullMarks': 4,
        'verified': 19,
        'idempotent': true,
      });
    },
    skip: Platform.environment['JIZHICHA_SIMULATE'] != '1'
        ? '设置 JIZHICHA_SIMULATE=1 运行 Node 模拟问卷'
        : false,
  );
}
