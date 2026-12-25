import 'dart:math' show Random;

import 'package:flutter/material.dart';

import 'teaching_evaluation_plan.dart';
import 'teaching_evaluation_sheet.dart';
import 'teaching_local_run.dart'
    show teachingSampleCriteria, teachingSampleMaxima;
import 'teaching_plan_store.dart';
import 'teaching_rubric.dart';

const _term = 'offline-rehearsal-v1';
const _quota = 6;
const _courses = [
  '星图绘制',
  '月面地貌',
  '行星气象',
  '轨道设计',
  '深空摄影',
  '星际通信',
  '光帆原理',
  '环形城市',
  '彗星观测',
  '星港规划',
  '极光配色',
  '月球园艺',
  '失重运动',
  '太阳风速写',
  '火星建筑',
  '太空烹饪',
  '星云建模',
  '小行星采样',
  '银河漫游史',
];
const _criteria = teachingSampleCriteria;

// 先定义问卷及题序，再从问卷生成待评名单。题目上限不取自待验证的答卷。
const _weights = [
  teachingSampleMaxima,
  [5, 10, 5, 5, 10, 5, 10, 5, 5, 10, 5, 10, 5, 10],
  [5, 5, 10, 10, 5, 5, 10, 5, 10, 5, 5, 10, 10, 5],
];
final _surveys = [
  for (final (i, course) in _courses.indexed)
    TeachingSurvey(
      id: 'offline-$i',
      teacher: '示例教师 ${(i + 1).toString().padLeft(2, '0')}',
      course: course,
    ),
];
final _forms = {
  for (final (i, row) in _surveys.indexed)
    row.id: _weights[i % _weights.length],
};

TeachingEvaluationPlan _fresh() =>
    TeachingEvaluationPlan(_surveys, remainingExcellent: _quota);

Map<String, List<int>> _rehearse(TeachingEvaluationPlan plan, int seed) {
  final scores = <String, List<int>>{};
  for (final entry in plan.entries) {
    final maxima = _forms[entry.id];
    if (maxima == null || maxima.length != _criteria.length) {
      throw StateError('题目与课程不匹配');
    }
    final parts = distributeTeachingScoreForEntry(entry, maxima, seed: seed);
    if (parts.length != maxima.length ||
        parts.reduce((a, b) => a + b) != entry.score ||
        parts.indexed.any((p) => p.$2 < 0 || p.$2 > maxima[p.$1])) {
      throw StateError('分项与总分不符');
    }
    scores[entry.id] = parts;
  }
  if (scores.length != _forms.length || plan.excellentCount != _quota) {
    throw StateError('名单或名额不匹配');
  }
  return scores;
}

class TeachingRehearsalPage extends StatelessWidget {
  const TeachingRehearsalPage({super.key, required this.studentId});
  final String studentId;

  @override
  Widget build(BuildContext context) {
    final id = studentId.trim();
    return _Rehearsal(key: ValueKey(id), studentId: id);
  }
}

class _Rehearsal extends StatefulWidget {
  const _Rehearsal({super.key, required this.studentId});
  final String studentId;

  @override
  State<_Rehearsal> createState() => _RehearsalState();
}

class _RehearsalState extends State<_Rehearsal> {
  // clear() 清除整个账号的所有学期，因此演练也使用独立的账号键。
  late final _store = widget.studentId.isEmpty
      ? null
      : TeachingPlanStore(studentId: '$_term:${widget.studentId}', term: _term);
  var _plan = _fresh();
  late String _saved;
  int _seed = Random.secure().nextInt(1 << 31);
  Map<String, List<int>> _scores = {};
  String? _ran;
  bool _loading = true;
  bool _loadFailed = false;
  bool _busy = false;
  bool _hasDraft = false;

  bool get _dirty =>
      !_loading && !_loadFailed && _saved != _plan.editingSnapshot;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final seed = await _store?.restore(_plan);
      if (!mounted) return;
      setState(() {
        _hasDraft = seed != null;
        _seed = seed ?? _seed;
        _saved = _plan.editingSnapshot;
        _loading = _loadFailed = false;
      });
    } on Exception {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      }
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _example() => setState(() {
    // 只补空位，不改动已经选好的分数和评语。
    for (final row in _plan.pending) {
      if (!_plan.canSelectExcellent) break;
      if (_plan.scoreFor(row.id) == 89) {
        _plan.setExcellent(
          row.id,
          true,
          score: _plan.excellentCount < 4 ? 100 : 99,
        );
      }
    }
    _scores = {};
  });

  Future<String?> _save({bool run = false}) async {
    if (!mounted || _busy) return '请稍候';
    if (run && _plan.availableExcellent != 0) {
      return '还需选择 ${_plan.availableExcellent} 个优秀';
    }
    setState(() => _busy = true);
    try {
      final scores = run ? _rehearse(_plan, _seed) : null;
      final snapshot = _plan.editingSnapshot;
      await _store?.save(_plan, seed: _seed);
      if (!mounted) return null;
      setState(() {
        if (_store != null) _saved = snapshot;
        _hasDraft = _store != null;
        if (scores != null) {
          _scores = scores;
          _ran = snapshot;
        }
      });
      return null;
    } on StateError {
      return '演练核对失败，请检查方案';
    } on Exception {
      return '未能保存方案，请重试';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveHere({bool run = false}) async {
    final error = await _save(run: run);
    if (mounted && error != null) _message(error);
  }

  Future<void> _edit([String? id]) async {
    if (id == null) {
      await showTeachingEvaluationSheet(
        context,
        _plan,
        save: () => _save(run: true),
        saveLabel: _store == null ? '开始演练' : '保存并演练',
        savingLabel: '演练中',
      );
    } else {
      await editTeachingReview(context, _plan, id: id);
    }
    if (!mounted) return;
    setState(() {
      if (_ran != _plan.editingSnapshot) _scores = {};
    });
  }

  Future<void> _leave() async {
    if (_busy || !_dirty || ModalRoute.of(context)?.isCurrent != true) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('退出演练？'),
        content: Text(_store == null ? '退出后本次选择将丢失。' : '方案有未保存的修改。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('继续编辑'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, 'discard'),
            child: const Text('放弃修改'),
          ),
          if (_store != null)
            FilledButton(
              onPressed: () => Navigator.pop(dialog, 'save'),
              child: const Text('保存并退出'),
            ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'save') {
      final error = await _save();
      if (!mounted) return;
      if (error != null) return _message(error);
    }
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
  }

  Future<void> _reset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('重置演练？'),
        content: const Text('清空这次演练的选择、评语和已存方案。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('重置'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _store?.clear();
      if (!mounted) return;
      setState(() {
        _plan = _fresh();
        _saved = _plan.editingSnapshot;
        _seed = Random.secure().nextInt(1 << 31);
        _hasDraft = false;
        _ran = null;
        _scores = {};
      });
    } on Exception {
      if (mounted) _message('重置失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _details(TeachingEvaluationEntry entry) {
    final maxima = _forms[entry.id]!;
    final scores = _scores[entry.id]!;
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .85,
        child: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(entry.survey.course),
                subtitle: Text('${entry.survey.teacher} · 合计 ${entry.score} 分'),
                trailing: IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(sheet),
                  icon: const Icon(Icons.close),
                ),
              ),
              if (entry.score == 100) Text('满分理由：${entry.fullScoreReason}'),
              Text('末尾评价：${entry.comment}'),
              const Divider(height: 24),
              for (final (i, label) in _criteria.indexed)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Expanded(child: Text('${i + 1}. $label')),
                      Text('${scores[i]} / ${maxima[i]}'),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    final theme = Theme.of(context);
    final selected = _plan.excellentCount;
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _scores.isEmpty
                  ? '${_courses.length} 门虚构课程'
                  : '演练完成 · ${_scores.length} 门已核对',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text('优秀 $selected / $_quota · 良好 ${_courses.length - selected}'),
            if (_store == null || _dirty || _hasDraft)
              Text(
                _store == null
                    ? '仅本次演练'
                    : _dirty
                    ? '方案未保存'
                    : '方案已保存',
                style: theme.textTheme.bodySmall,
              ),
            if (_plan.canSelectExcellent)
              TextButton.icon(
                onPressed: _busy ? null : _example,
                icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                label: Text(selected == 0 ? '使用示例' : '补齐示例'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadFailed) {
      return Center(
        child: TextButton(
          onPressed: () {
            setState(() => _loading = true);
            _load();
          },
          child: const Text('读取失败，点击重试'),
        ),
      );
    }
    final entries = _plan.entries;
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: entries.length + 1,
            itemBuilder: (context, i) {
              if (i == 0) return _header();
              final entry = entries[i - 1];
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: Text(entry.survey.course),
                subtitle: Text(
                  '${entry.survey.teacher} · ${entry.score == 89 ? '良好' : '优秀'}',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${entry.score} 分'),
                    const SizedBox(width: 4),
                    Icon(
                      _scores.isEmpty
                          ? Icons.edit_outlined
                          : Icons.chevron_right,
                      size: 18,
                    ),
                  ],
                ),
                enabled: !_busy,
                onTap: () =>
                    _scores.isEmpty ? _edit(entry.id) : _details(entry),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _busy ? null : () => _edit(),
                  child: const FittedBox(child: Text('编辑方案')),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _busy || _plan.availableExcellent != 0
                      ? null
                      : () => _saveHere(run: true),
                  child: FittedBox(
                    child: Text(_scores.isEmpty ? '一键演练' : '再次演练'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: !_busy && !_dirty,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _leave();
    },
    child: Scaffold(
      appBar: AppBar(
        title: const FittedBox(child: Text('离线演练')),
        actions: [
          if (_store != null && _dirty)
            IconButton(
              tooltip: '保存草稿',
              onPressed: _busy ? null : () => _saveHere(),
              icon: const Icon(Icons.save_outlined),
            ),
          IconButton(
            tooltip: '重置',
            onPressed: !_busy && (_dirty || _hasDraft || _scores.isNotEmpty)
                ? _reset
                : null,
            icon: const Icon(Icons.restart_alt),
          ),
        ],
      ),
      body: SafeArea(top: false, child: _body()),
    ),
  );
}
