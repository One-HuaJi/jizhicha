import 'dart:convert';

import 'package:flutter/widgets.dart' show StringCharacters;

class TeachingSurvey {
  const TeachingSurvey({
    required this.id,
    required this.teacher,
    required this.course,
    this.completed = false,
  });

  final String id;
  final String teacher;
  final String course;
  final bool completed;
}

class TeachingEvaluationEntry {
  const TeachingEvaluationEntry._(
    this.survey,
    this.score,
    this.fullScoreReason,
    this.comment,
  );

  final TeachingSurvey survey;
  final int score;
  final String fullScoreReason;
  final String comment;
  String get id => survey.id;

  Map<String, Object> toJson() => {
    'id': id,
    'score': score,
    'fullScoreReason': fullScoreReason,
    'comment': comment,
  };
}

class TeachingEvaluationPlan {
  TeachingEvaluationPlan(
    Iterable<TeachingSurvey> surveys, {
    this.remainingExcellent,
  }) {
    final quota = remainingExcellent;
    if (quota != null && quota < 0) {
      throw RangeError.value(quota, 'remainingExcellent');
    }
    // 分页可能重复展示同一问卷，已完成状态优先。
    for (final survey in surveys) {
      if (survey.id.trim().isEmpty) {
        throw ArgumentError('问卷缺少编号');
      }
      final existing = _pending[survey.id];
      if (existing != null &&
          (existing.teacher != survey.teacher ||
              existing.course != survey.course)) {
        throw ArgumentError('问卷编号与教师或课程不匹配');
      }
      if (existing == null || survey.completed) {
        _pending[survey.id] = survey;
      }
    }
    _pending.removeWhere((_, survey) => survey.completed);
  }

  /// 平台返回的本次剩余名额，已经扣除了已提交的优秀问卷。
  final int? remainingExcellent;
  final _pending = <String, TeachingSurvey>{};
  late final List<TeachingSurvey> pending = List.unmodifiable(_pending.values);
  final _excellent = <String, int>{};
  final _reasons = <String, String>{};
  final _comments = <String, String>{};
  String _defaultFullScoreReason = '该教师尽职尽责，完全符合满分';
  String _defaultComment = '-';

  String get defaultFullScoreReason => _defaultFullScoreReason;
  String get defaultComment => _defaultComment;
  String? fullScoreReasonOverride(String id) => _reasons[id];
  String? commentOverride(String id) => _comments[id];

  /// 只用于当前编辑器判断是否有未保存的修改，不写入日志或存储。
  String get editingSnapshot => jsonEncode([
    remainingExcellent,
    defaultFullScoreReason,
    defaultComment,
    for (final row in pending)
      [
        row.id,
        scoreFor(row.id),
        fullScoreReasonOverride(row.id),
        commentOverride(row.id),
      ],
  ]);

  int get excellentCount => _excellent.length;
  int? get availableExcellent =>
      remainingExcellent == null ? null : remainingExcellent! - excellentCount;
  bool get canSelectExcellent =>
      (availableExcellent ?? 0) > 0 && excellentCount < pending.length;

  TeachingSurvey _surveyFor(String id) =>
      _pending[id] ?? (throw ArgumentError('问卷不在待评列表中'));

  int scoreFor(String id) {
    _surveyFor(id);
    return _excellent[id] ?? 89;
  }

  bool setExcellent(String id, bool selected, {int score = 100}) {
    if (!_pending.containsKey(id)) return false;
    if (!selected) {
      _excellent.remove(id);
      return true;
    }
    if (score != 99 && score != 100) return false;
    if (!_excellent.containsKey(id) && !canSelectExcellent) return false;
    _excellent[id] = score;
    return true;
  }

  static void _validateReview(String? fullScoreReason, String? comment) {
    if (fullScoreReason != null && fullScoreReason.trim().isEmpty) {
      throw ArgumentError('满分理由不能为空');
    }
    if (comment == null) return;
    if (comment.trim().isEmpty) throw ArgumentError('末尾评价不能为空');
    if (comment.characters.length > 300) {
      throw ArgumentError('末尾评价不能超过 300 字');
    }
  }

  void updateDefaults({String? fullScoreReason, String? comment}) {
    _validateReview(fullScoreReason, comment);
    if (fullScoreReason != null) _defaultFullScoreReason = fullScoreReason;
    if (comment != null) _defaultComment = comment;
  }

  void updateReview(
    String id, {
    String? fullScoreReason,
    String? comment,
    bool preserveOverrides = false,
  }) {
    _surveyFor(id);
    _validateReview(fullScoreReason, comment);
    if (!preserveOverrides && fullScoreReason == defaultFullScoreReason) {
      _reasons.remove(id);
    } else if (fullScoreReason != null) {
      _reasons[id] = fullScoreReason;
    }
    if (!preserveOverrides && comment == defaultComment) {
      _comments.remove(id);
    } else if (comment != null) {
      _comments[id] = comment;
    }
  }

  void resetReview(String id) {
    _surveyFor(id);
    _reasons.remove(id);
    _comments.remove(id);
  }

  bool hasCustomReview(String id) =>
      _reasons.containsKey(id) || _comments.containsKey(id);

  TeachingEvaluationEntry entryFor(String id) {
    final score = scoreFor(id);
    return TeachingEvaluationEntry._(
      _pending[id]!,
      score,
      score == 100 ? _reasons[id] ?? defaultFullScoreReason : '',
      _comments[id] ?? defaultComment,
    );
  }

  List<TeachingEvaluationEntry> get entries =>
      List.unmodifiable(_pending.keys.map(entryFor));
}
