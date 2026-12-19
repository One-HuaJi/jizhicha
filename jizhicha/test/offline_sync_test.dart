import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/academic_calendar.dart';
import 'package:jizhicha/jwxt_client.dart';
import 'package:jizhicha/offline_sync.dart';
import 'package:jizhicha/schedule_cache_store.dart';
import 'package:jizhicha/sync_cooldown.dart';

const _student = 'local-fixture';
const _current = '2026-2027-1';
const _older = '2025-2026-2';
const _oldTime = '2024-09-02T09:11:00.000';

class _Unavailable extends Fake implements JwxtClient {
  @override
  Future<String> fetchScheduleHtml(String term) async =>
      throw StateError('offline');

  @override
  Future<GradeFetchResult> getAllGrades({Iterable<String>? terms}) async =>
      throw StateError('offline');
}

class _AllGrades extends Fake implements JwxtClient {
  @override
  Future<GradeFetchResult> getAllGrades({Iterable<String>? terms}) async =>
      GradeFetchResult(
        grades: [
          for (final term in terms!) {'term': term, 'course': 'new'},
        ],
        failedTerms: const [],
        successfulTerms: terms.toList(),
      );
}

final class _TestFiles extends IOOverrides {
  _TestFiles(this.dir);
  final Directory dir;

  @override
  Directory createDirectory(String path) =>
      path.endsWith('jizhicha_offline') ? dir : super.createDirectory(path);
}

Future<void> _save({
  Map<String, String> schedules = const {},
  List<Map<String, String>> grades = const [],
  List<String> terms = const [],
}) => UserDataCacheStore.saveSnapshot(
  studentId: _student,
  scheduleHtmlByTerm: schedules,
  grades: grades,
  replaceGrades: false,
  replaceGradeTerms: terms,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('非全量课表显示实际保存的回退学期，不将查询范围当作成功通知', () {
    const result = OfflineSyncResult(
      savedTermCount: 1,
      gradeCount: 4,
      failedTerms: [_current],
      failedGradeTerms: [_older],
      gradesUpdated: true,
      schedulesUpdated: true,
      schedulesSkipped: false,
      gradesFetchedAll: true,
      savedScheduleTerm: _older,
    );
    expect(result.scheduleMessage, contains(_older));
    expect(result.scheduleMessage, isNot(contains('最新')));
    expect(result.gradeMessage, contains('部分学期'));
    expect(result.gradeMessage, isNot(contains('全部学期')));
    expect(
      result.message(schedules: true, grades: true),
      '${result.scheduleMessage}；${result.gradeMessage}',
    );
    expect(result.message(schedules: false, grades: true), result.gradeMessage);
  });

  test('空课表和合法空成绩表均不显示错误的更新条数', () {
    const result = OfflineSyncResult(
      savedTermCount: 0,
      gradeCount: 0,
      failedTerms: [],
      failedGradeTerms: [],
      gradesUpdated: true,
      schedulesUpdated: false,
      schedulesSkipped: false,
      savedGradeTerm: _current,
      emptyScheduleCount: 1,
    );
    expect(result.scheduleMessage, contains('暂无已发布课表'));
    expect(result.gradeMessage, contains('暂无成绩'));
    expect(result.gradeMessage, contains(_current));
    expect(
      result.message(schedules: true, grades: true),
      isNot(contains('已更新')),
    );
  });

  group('独立缓存', () {
    late Directory dir;
    late IOOverrides? previous;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('jzc-sync-');
      previous = IOOverrides.current;
      IOOverrides.global = _TestFiles(dir);
      messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
    });
    tearDown(() async {
      IOOverrides.global = previous;
      messenger.setMockMethodCallHandler(channel, null);
      await dir.delete(recursive: true);
    });
    Future<CachedUserData> profile() async =>
        (await UserDataCacheStore.loadProfile(_student, strict: true))!;

    Future<File> oldSnapshot() async {
      await _save(
        schedules: {_current: 'old', _older: 'old'},
        terms: [_current, _older],
        grades: [
          {'term': _current, 'course': 'A'},
          {'term': _older, 'course': 'B'},
        ],
      );
      final file = dir
          .listSync(recursive: true)
          .whereType<File>()
          .singleWhere((f) => f.path.endsWith('profile.json'));
      await file.writeAsString(
        jsonEncode({
          '_v': 1,
          'studentId': _student,
          'scheduleTerms': [_older, _current],
          'hasGrades': true,
          'savedAt': _oldTime,
        }),
      );
      return file;
    }

    test('旧版迁移后只推进本次成功资源和学期，合法空表也只清除相应学期', () async {
      await oldSnapshot();
      final old = DateTime.parse(_oldTime);
      expect((await profile()).gradeTimeFor(_older), old);
      await _save(schedules: {_current: 'new'});
      final first = await profile();
      expect(first.scheduleSavedAt[_older], old);
      expect(first.scheduleSavedAt[_current]!.isAfter(old), isTrue);
      expect(first.gradeTimeFor(null), old);
      expect(first.gradeTimeFor(_current), old);
      await _save(terms: [_older]);
      final second = await profile();
      expect(second.scheduleSavedAt, first.scheduleSavedAt);
      expect(second.gradeTimeFor(_current), old);
      expect(second.gradeTimeFor(_older)!.isAfter(old), isTrue);
      expect(second.gradeTimeFor(null), second.gradeTimeFor(_older));
      final rows = await UserDataCacheStore.loadGrades(_student);
      expect(rows.single['course'], 'A');
    });

    test('旧数据存在时教务请求全部失败，不改文件或提示成功', () async {
      final file = await oldSnapshot();
      final old = await file.readAsString();
      final result = await syncOfflineUserData(
        studentId: _student,
        scheduleTerm: _current,
        gradeTerm: _older,
        client: _Unavailable(),
      );
      expect(result.gradesUpdated || result.schedulesUpdated, isFalse);
      expect(result.failedGradeTerms, [_older]);
      expect(result.failedTerms, [_current]);
      expect(result.gradeMessage, contains('失败'));
      expect(result.scheduleMessage, contains('失败'));
      expect(await file.readAsString(), old);
      expect(
        await UserDataCacheStore.loadScheduleHtml(_student, _current),
        'old',
      );
      expect(await UserDataCacheStore.loadGrades(_student), hasLength(2));
    });

    test('空写入不创建快照；两类资源并发更新保留两份时间', () async {
      await _save(schedules: {_current: '   '});
      expect(await UserDataCacheStore.loadProfile(_student), isNull);
      await Future.wait([
        _save(schedules: {_current: 'new'}),
        _save(
          terms: [_older],
          grades: [
            {'term': _older, 'course': 'B'},
          ],
        ),
      ]);
      final merged = await profile();
      expect(merged.scheduleSavedAt.keys, [_current]);
      expect(merged.gradeSavedAt.keys, [_older]);
      expect(merged.gradeTimeFor(_current), isNull);
      expect(merged.gradeTimeFor(null), merged.gradeTimeFor(_older));
    });

    test('校历内全部成功只合并查询学期，不移除更早的历史成绩与时间', () async {
      const archived = '2001-2002-1';
      expect(AcademicCalendar.terms, isNot(contains(archived)));
      await _save(
        terms: [archived, _current],
        grades: [
          {'term': archived, 'course': '历史'},
          {'term': _current, 'course': '旧成绩'},
        ],
      );
      final old = (await profile()).gradeSavedAt[archived];
      final result = await syncOfflineUserData(
        studentId: _student,
        syncSchedules: false,
        gradeSyncScope: GradeSyncScope.all,
        client: _AllGrades(),
        cooldown: DataSyncCooldownController(),
      );
      expect(result.gradesFetchedAll && result.gradesUpdated, isTrue);
      expect(result.failedGradeTerms, isEmpty);
      final rows = await UserDataCacheStore.loadGrades(_student, strict: true);
      expect(rows, hasLength(AcademicCalendar.terms.length + 1));
      expect(
        rows.singleWhere((row) => row['term'] == archived)['course'],
        '历史',
      );
      expect(
        rows.singleWhere((row) => row['term'] == _current)['course'],
        'new',
      );
      final times = (await profile()).gradeSavedAt;
      expect(
        times.keys,
        unorderedEquals([archived, ...AcademicCalendar.terms]),
      );
      expect(old, isNotNull);
      expect(times[archived], old);
    });

    test('本地成绩损坏或缺失不按空表覆盖，失败后仍可再次保存', () async {
      final file = await oldSnapshot();
      final grades = File(
        '${file.parent.path}${Platform.pathSeparator}grades.json',
      );
      await grades.writeAsString('[');
      final before = await file.readAsString();
      await expectLater(
        _save(schedules: {_current: 'changed'}, terms: [_current]),
        throwsFormatException,
      );
      await expectLater(
        syncOfflineUserData(
          studentId: _student,
          syncSchedules: false,
          gradeSyncScope: GradeSyncScope.all,
          client: _AllGrades(),
          cooldown: DataSyncCooldownController(),
        ),
        throwsFormatException,
      );
      expect(await file.readAsString(), before);
      expect(
        await UserDataCacheStore.loadScheduleHtml(_student, _current),
        'old',
      );
      expect(await grades.readAsString(), '[');
      await grades.delete();
      await expectLater(
        UserDataCacheStore.loadGrades(_student, strict: true, expectFile: true),
        throwsA(isA<FileSystemException>()),
      );
      await grades.writeAsString('[]');
      await _save(terms: [_current]);
      expect((await profile()).gradeSavedAt.keys, [_current]);
    });
  });
}
