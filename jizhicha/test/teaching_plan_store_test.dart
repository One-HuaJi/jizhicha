import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/teaching_evaluation_plan.dart';
import 'package:jizhicha/teaching_plan_store.dart';

const _a = TeachingSurvey(id: '["课程甲","教师甲"]', teacher: '教师甲', course: '课程甲');
const _b = TeachingSurvey(
  id: 'https://example.invalid/b',
  teacher: '教师甲',
  course: '课程乙',
);
const _c = TeachingSurvey(id: 'third', teacher: '教师乙', course: '课程甲');

TeachingEvaluationPlan _plan({
  List<TeachingSurvey> rows = const [_a, _b, _c],
  int? quota = 2,
}) => TeachingEvaluationPlan(rows, remainingExcellent: quota);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = FlutterSecureStorage();
  TeachingPlanStore store([
    String id = 'student-alpha',
    String term = 'term-one',
  ]) => TeachingPlanStore(studentId: id, term: term, storage: storage);

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  TeachingEvaluationPlan appliedPlan() => _plan()
    ..setExcellent(_a.id, true)
    ..setExcellent(_b.id, true, score: 99)
    ..updateReview(_a.id, fullScoreReason: '教学认真', comment: '讲解清楚')
    ..updateReview(_c.id, comment: '适当增加实例');

  test('同一学生切换平台账号不沿用其他人的草稿或评语，未识别账号不回退', () async {
    Future<TeachingPlanStore?> open([String? name]) =>
        TeachingPlanStore.forSession(
          studentId: 'student-alpha',
          term: 'term-one',
          platformAccount: name,
        );
    final original = (await open('student-alpha'))!;
    await original.save(appliedPlan(), seed: 45);
    await original.rememberApplied(appliedPlan(), seed: 45);
    final other = (await open('different-account'))!;
    expect(await other.restore(_plan()), isNull);
    expect(await other.appliedEntry(_a.course, _a.teacher), isNull);
    await other.save(_plan(), seed: 77);
    expect(await (await open())!.restore(_plan()), 77);
    expect(await open(''), isNull);
    expect(await open(), isNull);
    expect(await (await open('student-alpha'))!.restore(_plan()), 45);
    expect(
      jsonEncode(await storage.readAll()),
      isNot(contains('different-account')),
    );
    await other.clear();
    expect(await storage.readAll(), isEmpty);
  });

  test('已填等级快照跨实例恢复，精确配对课程教师，不落盘姓名、账号、原编号', () async {
    final original = appliedPlan();
    final saving = store().rememberApplied(original, seed: 37);
    original.setExcellent(_a.id, false);
    original.updateReview(_a.id, comment: '修改后');
    await saving;
    final data = jsonEncode(await storage.readAll());
    for (final raw in [
      'student-alpha',
      'term-one',
      '课程甲',
      '课程乙',
      '教师甲',
      '教师乙',
      'example.invalid',
      'third',
    ]) {
      expect(data, isNot(contains(raw)));
    }
    final a = await store().appliedEntry(_a.course, _a.teacher);
    expect(a!.entry.toJson(), appliedPlan().entryFor(_a.id).toJson());
    expect(a.seed, 37);
    final b = await store().appliedEntry(_b.course, _b.teacher);
    expect(b!.entry.score, 99);
    expect(b.entry.fullScoreReason, isEmpty);
    final c = await store().appliedEntry(_c.course, _c.teacher);
    expect(c!.entry.score, 89);
    expect(c.entry.comment, '适当增加实例');
    expect(await store().appliedEntry(_b.course, _c.teacher), isNull);
    expect(await store().appliedEntry('课程 甲', _a.teacher), isNull);
    expect(await store().appliedEntry(_a.course, '教师甲 '), isNull);
    expect(
      await store('student-beta').appliedEntry(_a.course, _a.teacher),
      isNull,
    );
    expect(
      await store(
        'student-alpha',
        'term-two',
      ).appliedEntry(_a.course, _a.teacher),
      isNull,
    );
    expect(await store().restore(_plan()), isNull);
  });

  test('同学期按整份替换，与编辑草稿隔离；精确匹配后重建原名单组合编号', () async {
    final instance = store();
    await instance.save(appliedPlan(), seed: 13);
    await instance.rememberApplied(appliedPlan(), seed: 14);
    const row = TeachingSurvey(
      id: '["课程乙","教师甲"]',
      course: '课程 乙',
      teacher: '教师\u200b甲',
    );
    final newPlan = _plan(rows: [row], quota: 0);
    await instance.rememberApplied(newPlan, seed: 15);
    await instance.save(appliedPlan(), seed: 16);
    expect(await store().appliedEntry(_a.course, _a.teacher), isNull);
    expect(await store().appliedEntry(_b.course, _b.teacher), isNull);
    final result = await store().appliedEntry(row.course, row.teacher);
    expect(result!.entry.id, row.id);
    expect(result.entry.score, 89);
    expect(result.seed, 15);
    expect(await store().restore(_plan()), 16);
  });

  test('不接受未选满、空名单、同名同课多份问卷', () async {
    const ambiguous = TeachingSurvey(
      id: 'other',
      course: '课程甲',
      teacher: '教师甲',
    );
    for (final invalid in [
      _plan(),
      _plan(quota: null),
      _plan(rows: [], quota: 0),
      _plan(rows: [_a, ambiguous], quota: 0),
    ]) {
      await expectLater(
        store().rememberApplied(invalid, seed: 10),
        throwsArgumentError,
      );
    }
    expect(await storage.readAll(), isEmpty);
  });

  test('已填快照拒绝损坏、过期、未来时间和非法评语或分数', () async {
    await store().rememberApplied(appliedPlan(), seed: 37);
    final saved = (await storage.readAll()).entries.single;
    Future<void> reject(String data) async {
      await storage.write(key: saved.key, value: data);
      expect(await store().appliedEntry(_a.course, _a.teacher), isNull);
    }

    await reject('{');
    await reject('null');
    await reject(saved.value.replaceFirst('"seed":37', '"seed":0'));
    for (final change in <void Function(dynamic)>[
      (s) => s['at'] -= const Duration(days: 3).inMilliseconds,
      (s) => s['at'] += const Duration(hours: 1).inMilliseconds,
      (s) => s['rows'].values.first[0] = 98,
      (s) => s['rows'].values.first[1] = ' ',
      (s) => s['rows'].values.first[2] = '字' * 301,
      (s) => s['rows'].values.first[2] = 123,
    ]) {
      final data = jsonDecode(saved.value);
      final snapshot = data['snapshot'];
      change(snapshot);
      data['digest'] = sha256
          .convert(utf8.encode(jsonEncode([saved.key, snapshot])))
          .toString();
      await reject(jsonEncode(data));
    }
  });

  test('删除覆盖当前账号全部学期，全部删除清除其他账号，保留非评教数据', () async {
    await storage.write(key: 'unrelated', value: 'keep');
    await storage.write(key: 'jizhicha.teaching.session.v1.sample', value: '1');
    await storage.write(
      key: 'jizhicha.teaching.login.v1.sample.name',
      value: 'sample',
    );
    final a = store();
    final next = store('student-alpha', 'term-two');
    final b = store('student-beta');
    for (final instance in [a, next, b]) {
      await instance.rememberApplied(appliedPlan(), seed: 11);
    }
    await Future.wait([a.rememberApplied(appliedPlan(), seed: 12), a.clear()]);
    expect(await a.appliedEntry(_a.course, _a.teacher), isNull);
    expect(await next.appliedEntry(_a.course, _a.teacher), isNull);
    expect((await b.appliedEntry(_a.course, _a.teacher))!.seed, 11);
    expect(await TeachingPlanStore.clearAll(), isTrue);
    expect(await b.appliedEntry(_a.course, _a.teacher), isNull);
    expect(await storage.readAll(), {'unrelated': 'keep'});
  });

  test('删除所有本地账号时清理全部评教会话，原生失败不能报告成功', () async {
    const channel = MethodChannel('com.one.huaji/teaching_profile');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'clearAllProfiles');
      expect(call.arguments, isNull);
      calls++;
      if (calls == 3) throw PlatformException(code: 'busy');
      return calls == 1;
    });
    expect(await TeachingPlanStore.clearWebProfiles(), isTrue);
    expect(await TeachingPlanStore.clearWebProfiles(), isFalse);
    expect(await TeachingPlanStore.clearWebProfiles(), isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(await TeachingPlanStore.clearWebProfiles(), isFalse);
    expect(calls, 4);
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(await TeachingPlanStore.clearWebProfiles(), isTrue);
    expect(calls, 4);
  });

  test('账号和学期不能为空，键值均不写入身份、课程、教师或问卷编号', () async {
    expect(() => store(' '), throwsArgumentError);
    expect(() => store('student-alpha', ' '), throwsArgumentError);
    await store().save(_plan(), seed: 0);
    final raw = jsonEncode(await storage.readAll());
    for (final text in [
      'student-alpha',
      'term-one',
      '课程甲',
      '课程乙',
      '教师甲',
      '教师乙',
      'https:',
      'example.invalid',
      'third',
    ]) {
      expect(raw, isNot(contains(text)));
    }
  });

  test('名单重排、替换旧评分并恢复默认、单项覆盖和暂时未显示的满分理由', () async {
    final original = _plan()
      ..setExcellent(_a.id, true)
      ..setExcellent(_b.id, true, score: 99)
      ..updateReview(_a.id, comment: '与默认相同')
      ..updateReview(_b.id, fullScoreReason: '保留给满分')
      ..updateReview(_c.id, comment: '👍🏽' * 300)
      ..updateDefaults(fullScoreReason: '备课充分', comment: '与默认相同');
    await store().save(original, seed: 77);
    final target = _plan(rows: [_c, _b, _a])
      ..setExcellent(_b.id, true)
      ..setExcellent(_c.id, true)
      ..updateReview(_a.id, fullScoreReason: '旧理由')
      ..updateReview(_b.id, comment: '旧评价');
    expect(await store(' student-alpha ', ' term-one ').restore(target), 77);
    expect(target.pending.first.id, _c.id);
    for (final row in target.pending) {
      expect(
        target.entryFor(row.id).toJson(),
        original.entryFor(row.id).toJson(),
      );
    }
    target.updateDefaults(fullScoreReason: '新的理由', comment: '新的评价');
    expect(target.entryFor(_a.id).fullScoreReason, '新的理由');
    expect(target.entryFor(_a.id).comment, '与默认相同');
    expect(target.entryFor(_b.id).comment, '新的评价');
    target.setExcellent(_b.id, true);
    expect(target.entryFor(_b.id).fullScoreReason, '保留给满分');
    expect(target.entryFor(_c.id).comment, '👍🏽' * 300);
  });

  test('账号、学期、名单与配额独立；清理只作用于指定账号', () async {
    await storage.write(key: 'unrelated', value: 'keep');
    await store().save(_plan(), seed: 1);
    final userB = store('student-beta');
    final nextTerm = store('student-alpha', 'term-two');
    expect(await userB.restore(_plan()), isNull);
    expect(await nextTerm.restore(_plan()), isNull);
    for (final other in [
      _plan(quota: 1),
      _plan(quota: null),
      _plan(rows: [_a, _c]),
      _plan(
        rows: [
          _a,
          _b,
          const TeachingSurvey(id: 'third', teacher: '教师丙', course: '课程甲'),
        ],
      ),
      _plan(
        rows: [
          _a,
          _b,
          const TeachingSurvey(id: 'third', teacher: '教师乙', course: '课程丙'),
        ],
      ),
    ]) {
      expect(await store().restore(other), isNull);
    }
    await Future.wait([
      nextTerm.save(_plan(), seed: 2),
      userB.save(_plan(), seed: 3),
      store().save(_plan(quota: 1), seed: 4),
    ]);
    expect(await store().restore(_plan()), 1);
    expect(await nextTerm.restore(_plan()), 2);
    expect(await store().restore(_plan(quota: 1)), 4);
    await Future.wait([store().save(_plan(), seed: 5), store().clear()]);
    expect(await store().restore(_plan()), isNull);
    expect(await store().restore(_plan(quota: 1)), isNull);
    expect(await nextTerm.restore(_plan()), isNull);
    expect(await userB.restore(_plan()), 3);
    expect(await storage.read(key: 'unrelated'), 'keep');
  });

  test('保存时快照不随编辑变更，相同名单只恢复最后一次保存', () async {
    final plan = _plan()..setExcellent(_a.id, true);
    final saving = store().save(plan, seed: 0);
    plan.setExcellent(_a.id, false);
    await saving;
    final fresh = _plan();
    expect(await store().restore(fresh), 0);
    expect(fresh.scoreFor(_a.id), 100);
    await store().save(plan, seed: 42);
    expect(await store().restore(fresh), 42);
    expect(fresh.scoreFor(_a.id), 89);
  });

  test('全量删除按调用顺序执行，之后的恢复不能读到删除前的方案', () async {
    final instance = store();
    await instance.save(_plan(), seed: 10);
    final clearing = TeachingPlanStore.clearAll();
    final reading = instance.restore(_plan());
    expect(await clearing, isTrue);
    expect(await reading, isNull);
  });

  test('损坏、错误类型、超额和末行非法均不部分修改当前方案', () async {
    await store().save(_plan()..setExcellent(_a.id, true), seed: 73);
    final saved = (await storage.readAll()).entries.single;
    final target = _plan()
      ..updateDefaults(fullScoreReason: '旧理由', comment: '旧评价')
      ..setExcellent(_c.id, true, score: 99)
      ..updateReview(_a.id, comment: '保留覆盖');
    final before = target.entries.map((e) => e.toJson()).toList();
    Future<void> reject(String value) async {
      await storage.write(key: saved.key, value: value);
      expect(await store().restore(target), isNull);
      expect(target.entries.map((e) => e.toJson()).toList(), before);
      expect(target.defaultFullScoreReason, '旧理由');
      expect(target.defaultComment, '旧评价');
    }

    for (final bad in [
      '{',
      'null',
      '[]',
      '{}',
      saved.value.replaceFirst('"seed":73', '"seed":41'),
    ]) {
      await reject(bad);
    }
    for (final badRow in [
      [88, null, null],
      [89, ' ', null],
      [89, null, '字' * 301],
      [89, 1, null],
      [89],
      [100, null, null],
    ]) {
      final data = jsonDecode(saved.value) as Map<String, dynamic>;
      final fingerprint = data.keys.single;
      final record = data[fingerprint];
      final plan = record['plan'];
      plan['rows'][0][0] = 100;
      plan['rows'][1][0] = 99;
      plan['rows'][2] = badRow;
      // 重算摘要，让这些用例覆盖方案语义校验，而非仅触发摘要不符。
      record['digest'] = sha256
          .convert(utf8.encode(jsonEncode([fingerprint, plan])))
          .toString();
      await reject(jsonEncode(data));
    }
  });
}
