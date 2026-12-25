import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'teaching_evaluation_plan.dart';

String _digest(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

/// 方案、诊断和全量删除共用顺序，避免旧写入在删除之后又把数据写回。
abstract final class TeachingStorageQueue {
  static Future<void>? _tail;

  static Future<T> run<T>(Future<T> Function() task) {
    final next = (_tail ?? Future<void>.value()).then((_) => task());
    final done = _tail = next.then<void>((_) {}, onError: (Object _) {});
    done.whenComplete(() {
      if (identical(_tail, done)) _tail = null;
    });
    return next;
  }
}

class TeachingPlanStore {
  TeachingPlanStore({
    required String studentId,
    required String term,
    FlutterSecureStorage? storage,
  }) : _storage = storage ?? const FlutterSecureStorage(),
       _key = 'jizhicha.teaching.v1.${_digest(studentId.trim())}',
       _term = term.trim() {
    if (studentId.trim().isEmpty || _term.isEmpty) {
      throw ArgumentError('保存评分方案需要账号和学期');
    }
  }

  final FlutterSecureStorage _storage;
  final String _key;
  final String _term;

  // 一个稽之查账号可能先后填写不同的平台账号。沿用旧版同号方案；
  // 其他账号使用各自的学期分区。分区标签仅作缓存索引，不是登录凭证。
  static Future<TeachingPlanStore?> forSession({
    required String studentId,
    required String term,
    String? platformAccount,
  }) async {
    final student = studentId.trim();
    if (student.isEmpty || term.trim().isEmpty) return null;
    const secure = FlutterSecureStorage();
    final key = 'jizhicha.teaching.v1.${_digest(student)}.scope';
    final account = platformAccount?.trim();
    try {
      final scope = await TeachingStorageQueue.run(() async {
        if (account == null) return await secure.read(key: key) ?? 'self';
        final value = account.isEmpty
            ? 'unknown'
            : account == student
            ? 'self'
            : _digest([student, account]);
        await secure.write(key: key, value: value);
        return value;
      }).timeout(const Duration(seconds: 5));
      if (scope != 'self' && !RegExp(r'^[0-9a-f]{64}$').hasMatch(scope)) {
        return null;
      }
      return TeachingPlanStore(
        studentId: student,
        term: scope == 'self' ? term : '$term:$scope',
      );
    } on Exception {
      // 不能确定账号时只用本次内存方案，不退回另一个账号的评论。
      return null;
    }
  }

  // 与可反复编辑的方案分开，每个账号、学期只保留最近一次已写入等级的快照。
  String get _appliedPrefix => '$_key.applied.';
  String get _appliedKey => '$_appliedPrefix${_digest(_term)}';
  static const _appliedLifetime = Duration(days: 3);

  Future<void> rememberApplied(
    TeachingEvaluationPlan plan, {
    required int seed,
  }) async {
    if (plan.pending.isEmpty || plan.availableExcellent != 0) {
      throw ArgumentError('等级选择尚未完成');
    }
    final key = _appliedKey;
    final rows = <String, List<Object>>{};
    for (final entry in plan.entries) {
      final row = entry.survey;
      final id = _digest([key, row.course, row.teacher]);
      if (row.course.trim().isEmpty ||
          row.teacher.trim().isEmpty ||
          rows.containsKey(id)) {
        throw ArgumentError('课程或教师无法唯一匹配');
      }
      rows[id] = [entry.score, entry.fullScoreReason, entry.comment];
    }
    final snapshot = {
      'at': DateTime.now().millisecondsSinceEpoch,
      'seed': seed,
      'rows': rows,
    };
    final data = jsonEncode({
      'snapshot': snapshot,
      'digest': _digest([key, snapshot]),
    });
    await TeachingStorageQueue.run(() => _storage.write(key: key, value: data));
  }

  Future<({TeachingEvaluationEntry entry, int seed})?> appliedEntry(
    String course,
    String teacher,
  ) => TeachingStorageQueue.run(() async {
    final key = _appliedKey;
    final raw = await _storage.read(key: key);
    if (raw == null) return null;
    try {
      if (jsonDecode(raw) case {
        'snapshot':
            {
              'at': int at,
              'seed': int seed,
              'rows': Map<String, dynamic> rows,
            } &&
            final snapshot,
        'digest': String digest,
      }) {
        final age = DateTime.now().millisecondsSinceEpoch - at;
        if (age < 0 ||
            age >= _appliedLifetime.inMilliseconds ||
            digest != _digest([key, snapshot])) {
          await _storage.delete(key: key);
          return null;
        }
        // 精确匹配原文后才重建与名单解析器相同的组合键，空格差异不跨课套用。
        if (rows[_digest([key, course, teacher])] case [
          int score,
          String reason,
          String comment,
        ]) {
          if ((score == 100 ? reason.trim().isEmpty : reason.isNotEmpty) ||
              course.trim().isEmpty ||
              teacher.trim().isEmpty) {
            return null;
          }
          final id = jsonEncode([
            for (final field in [course, teacher])
              field.replaceAll(RegExp(r'[\s\u200b]+'), ''),
          ]);
          final plan = TeachingEvaluationPlan([
            TeachingSurvey(id: id, course: course, teacher: teacher),
          ], remainingExcellent: 1);
          if (score != 89 && !plan.setExcellent(id, true, score: score)) {
            return null;
          }
          plan.updateReview(
            id,
            fullScoreReason: score == 100 ? reason : null,
            comment: comment,
          );
          return (entry: plan.entryFor(id), seed: seed);
        }
      }
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
    return null;
  });

  // 问卷编号可能直接包含课程和姓名。只保存排序后的分值及覆盖项。
  List<TeachingSurvey> _ordered(TeachingEvaluationPlan plan) =>
      plan.pending.toList()..sort((a, b) => a.id.compareTo(b.id));

  String _fingerprint(List<TeachingSurvey> rows, int? quota) => _digest([
    _key,
    _term,
    quota,
    for (final row in rows) [row.id, row.teacher, row.course],
  ]);

  Future<Map<String, dynamic>> _read() async {
    final raw = await _storage.read(key: _key);
    if (raw != null) {
      try {
        final data = jsonDecode(raw);
        if (data is Map<String, dynamic>) return data;
      } on FormatException {
        return {};
      }
    }
    return {};
  }

  Future<void> save(TeachingEvaluationPlan plan, {required int seed}) {
    final rows = _ordered(plan);
    final fingerprint = _fingerprint(rows, plan.remainingExcellent);
    final snapshot = {
      'seed': seed,
      'reason': plan.defaultFullScoreReason,
      'comment': plan.defaultComment,
      'rows': [
        for (final row in rows)
          [
            plan.scoreFor(row.id),
            plan.fullScoreReasonOverride(row.id),
            plan.commentOverride(row.id),
          ],
      ],
    };
    return TeachingStorageQueue.run(() async {
      final data = await _read();
      data[fingerprint] = {
        'plan': snapshot,
        'digest': _digest([fingerprint, snapshot]),
      };
      await _storage.write(key: _key, value: jsonEncode(data));
    });
  }

  Future<int?> restore(TeachingEvaluationPlan plan) => TeachingStorageQueue.run(
    () async {
      final rows = _ordered(plan);
      final fingerprint = _fingerprint(rows, plan.remainingExcellent);
      final record = (await _read())[fingerprint];
      if (record case {
        'plan':
            {
              'seed': int seed,
              'reason': String reason,
              'comment': String comment,
              'rows': List<Object?> saved,
            } &&
            final snapshot,
        'digest': String digest,
      }) {
        if (saved.length != rows.length ||
            digest != _digest([fingerprint, snapshot])) {
          return null;
        }
        bool apply(TeachingEvaluationPlan target) {
          target.updateDefaults(fullScoreReason: reason, comment: comment);
          for (final row in rows) {
            target.setExcellent(row.id, false);
            target.resetReview(row.id);
          }
          for (var i = 0; i < rows.length; i++) {
            if (saved[i] case [
              int score,
              String? customReason,
              String? customComment,
            ]) {
              final id = rows[i].id;
              if (score != 89 && !target.setExcellent(id, true, score: score)) {
                return false;
              }
              target.updateReview(
                id,
                fullScoreReason: customReason,
                comment: customComment,
                preserveOverrides: true,
              );
            } else {
              return false;
            }
          }
          return true;
        }

        // 先在相同名额的空方案上校验每一行，全部通过后同步替换。
        try {
          final check = TeachingEvaluationPlan(
            rows,
            remainingExcellent: plan.remainingExcellent,
          );
          if (!apply(check)) return null;
        } on ArgumentError {
          return null;
        }
        apply(plan);
        return seed;
      }
      return null;
    },
  );

  /// 只删除当前账号的所有学期和名单，不触碰教务、校园网或其他学生。
  Future<void> clear() => TeachingStorageQueue.run(() async {
    await _storage.delete(key: _key);
    await _storage.delete(key: '$_key.scope');
    final keys = (await _storage.readAll()).keys
        .where((k) => k.startsWith(_appliedPrefix))
        .toList();
    for (final key in keys) {
      await _storage.delete(key: key);
    }
  });

  static Future<bool> clearWebProfiles() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.windows)) {
      return true;
    }
    try {
      return await const MethodChannel('com.one.huaji/teaching_profile')
              .invokeMethod<bool>('clearAllProfiles')
              .timeout(const Duration(seconds: 5)) ==
          true;
    } on Exception {
      return false;
    }
  }

  static Future<bool> clearAll() => TeachingStorageQueue.run(() async {
    const storage = FlutterSecureStorage();
    try {
      final keys = (await storage.readAll()).keys.where(
        (key) =>
            key.startsWith('jizhicha.teaching.v1.') ||
            key.startsWith('jizhicha.teaching.login.v1.') ||
            key.startsWith('jizhicha.teaching.session.v1.') ||
            key.startsWith('jizhicha.teaching.log.v1.'),
      );
      for (final key in keys.toList()) {
        await storage.delete(key: key);
      }
      return true;
    } on Exception {
      return false;
    }
  });
}
