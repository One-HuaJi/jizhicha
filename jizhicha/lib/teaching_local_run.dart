import 'package:flutter/material.dart';

import 'teaching_evaluation_plan.dart';
import 'teaching_rubric.dart';

const teachingSampleCriteria = [
  '课程目标',
  '课前准备',
  '内容组织',
  '知识讲解',
  '重点分析',
  '案例运用',
  '教学节奏',
  '课堂互动',
  '提问引导',
  '实践指导',
  '作业反馈',
  '答疑质量',
  '学习收获',
  '资源分享',
];
const teachingSampleMaxima = [10, 5, 10, 5, 10, 5, 10, 5, 10, 5, 10, 5, 5, 5];

typedef TeachingLocalResult = ({
  TeachingEvaluationEntry entry,
  List<int> scores,
});

/// 只从本次选择生成内存快照，不关联网页会话，也不持有可编辑的方案。
class TeachingLocalRun {
  TeachingLocalRun._(this.rows, this.excellentCount);

  final List<TeachingLocalResult> rows;
  final int excellentCount;
  int get goodCount => total - excellentCount;
  int get itemCount => teachingSampleMaxima.length;
  int get total => rows.length;

  factory TeachingLocalRun.execute(
    TeachingEvaluationPlan plan, {
    required int seed,
  }) {
    final quota = plan.remainingExcellent;
    final pending = plan.pending;
    if (pending.isEmpty || quota == null || plan.excellentCount != quota) {
      throw StateError('请核对名单和优秀名额');
    }
    final roster = {for (final row in pending) row.id: row};
    if (roster.length != pending.length) throw StateError('问卷编号重复');
    final excellent = <TeachingLocalResult>[];
    final good = <TeachingLocalResult>[];
    for (final entry in plan.entries) {
      final row = roster.remove(entry.id);
      if (row == null ||
          row.completed ||
          row.id.trim().isEmpty ||
          row.course.trim().isEmpty ||
          row.teacher.trim().isEmpty ||
          row.course != entry.survey.course ||
          row.teacher != entry.survey.teacher) {
        throw StateError('课程与名单不匹配');
      }
      final score = entry.score;
      if (score != 89 && score != 99 && score != 100) {
        throw StateError('目标分数无效');
      }
      if ((score == 100
              ? entry.fullScoreReason.trim().isEmpty
              : entry.fullScoreReason.isNotEmpty) ||
          entry.comment.trim().isEmpty ||
          entry.comment.characters.length > 300) {
        throw StateError('请核对满分理由和末尾评价');
      }
      final scores = distributeTeachingScoreForEntry(
        entry,
        teachingSampleMaxima,
        seed: seed,
      );
      if (scores.length != teachingSampleCriteria.length ||
          scores.reduce((a, b) => a + b) != score ||
          scores.indexed.any(
            (item) => item.$2 < 0 || item.$2 > teachingSampleMaxima[item.$1],
          )) {
        throw StateError('分项与目标分数不符');
      }
      (score == 89 ? good : excellent).add((entry: entry, scores: scores));
    }
    if (roster.isNotEmpty || excellent.length != quota) {
      throw StateError('名单或名额有变化');
    }
    return TeachingLocalRun._(
      List.unmodifiable([...excellent, ...good]),
      excellent.length,
    );
  }
}

class TeachingLocalRunPage extends StatelessWidget {
  const TeachingLocalRunPage({super.key, required this.run, this.onLog});
  final TeachingLocalRun run;
  final void Function(BuildContext context)? onLog;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const FittedBox(child: Text('本地运行结果')),
        actions: [
          if (onLog != null)
            IconButton(
              tooltip: '诊断日志',
              onPressed: () => onLog!(context),
              icon: const Icon(Icons.receipt_long_outlined),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          itemCount: run.total + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '优秀 ${run.excellentCount} · 良好 ${run.goodCount}',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '模拟细则 ${run.itemCount} 项 · 未提交到平台',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const Divider(height: 24),
                ],
              );
            }
            final (:entry, :scores) = run.rows[index - 1];
            final grade = entry.score == 89 ? '良好' : '优秀';
            return ExpansionTile(
              key: PageStorageKey(index),
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              title: Text(entry.survey.course),
              subtitle: Text(
                '${entry.survey.teacher} · $grade · ${entry.score} 分',
              ),
              children: [
                if (entry.score == 100) Text('满分理由：${entry.fullScoreReason}'),
                Text('末尾评价：${entry.comment}'),
                const SizedBox(height: 8),
                for (final (i, label) in teachingSampleCriteria.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(child: Text('${i + 1}. $label')),
                        Text('${scores[i]} / ${teachingSampleMaxima[i]}'),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
