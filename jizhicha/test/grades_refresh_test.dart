import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/app_settings.dart';
import 'package:jizhicha/campus_environment.dart';
import 'package:jizhicha/grades_page.dart';
import 'package:jizhicha/offline_sync.dart';
import 'package:jizhicha/schedule_cache_store.dart';
import 'package:jizhicha/theme.dart';

const first = '2025-2026-1';
const second = '2025-2026-2';

GradeSnapshot snapshot({String score = '86'}) => (
  profile: CachedUserData(
    studentId: 'local',
    savedAt: DateTime(2026, 9, 4),
    scheduleTerms: const [],
    hasGrades: true,
    gradeSavedAt: {
      first: DateTime(2026, 1, 8, 9),
      second: DateTime(2026, 7, 2, 10),
    },
  ),
  settings: AppSettings(),
  grades: [
    {'term': first, 'course': '代数', 'grade': score},
    {'term': second, 'course': '几何', 'grade': '95'},
  ],
);

OfflineSyncResult result({bool updated = true, bool partial = false}) =>
    OfflineSyncResult(
      savedTermCount: 0,
      gradeCount: updated ? 1 : 0,
      failedTerms: const [],
      failedGradeTerms: !updated || partial ? [second] : [],
      gradesUpdated: updated,
      schedulesUpdated: false,
      schedulesSkipped: true,
    );

Future<void> open(WidgetTester tester, GradesPage page) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(430, 950);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: page));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => addTearDown(campusEnvironment.dispose));

  testWidgets('同步中保留列表与学期选择，更新失败后重试仍使用原筛选', (tester) async {
    var reads = 0;
    var attempts = 0;
    final pending = Completer<OfflineSyncResult>();
    await open(
      tester,
      GradesPage(
        studentId: 'local',
        loadSnapshot: (_) async => snapshot(score: ++reads == 1 ? '86' : '89'),
        refresh: (_, _) async => ++attempts == 1 ? pending.future : result(),
      ),
    );
    expect(find.textContaining('2026-07-02 10:00'), findsOneWidget);
    await tester.tap(find.text('全部学期'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(first).last);
    await tester.pumpAndSettle();
    expect(find.textContaining('2026-01-08 09:00'), findsOneWidget);
    await tester.tap(find.text('更新成绩'));
    await tester.pump();
    expect(find.text('更新中'), findsOneWidget);
    expect(find.text('成绩学期'), findsOneWidget);
    expect(find.text('代数'), findsOneWidget);
    expect(find.text('几何'), findsNothing);
    await tester.tap(find.text('更新中'));
    expect(attempts, 1);
    pending.completeError(StateError('not for display'));
    await tester.pumpAndSettle();
    expect(find.text('86'), findsOneWidget);
    expect(find.textContaining('成绩更新失败'), findsOneWidget);
    expect(find.textContaining('not for display'), findsNothing);
    expect(reads, 1);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(reads, 2);
    expect(find.text('89'), findsOneWidget);
    expect(find.text('几何'), findsNothing);
    expect(find.text('重试'), findsNothing);
    expect(find.textContaining('2026-01-08 09:00'), findsOneWidget);
  });

  testWidgets('零成功不重读或提示成功，部分成功正常显示已保存的结果', (tester) async {
    final failed = result(updated: false);
    final partial = result(partial: true);
    var reads = 0;
    var attempts = 0;
    await open(
      tester,
      GradesPage(
        studentId: 'local',
        loadSnapshot: (_) async => snapshot(score: ++reads == 1 ? '86' : '88'),
        refresh: (_, _) async => ++attempts == 1 ? failed : partial,
      ),
    );
    await tester.tap(find.text('更新成绩'));
    await tester.pumpAndSettle();
    expect(find.text(failed.gradeMessage), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('86'), findsOneWidget);
    expect(reads, 1);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text(partial.gradeMessage), findsOneWidget);
    expect(find.text('88'), findsOneWidget);
    expect(reads, 2);
  });

  testWidgets('更新后读取失败仍可看旧成绩，重读不再发同步请求', (tester) async {
    var reads = 0;
    var requests = 0;
    await open(
      tester,
      GradesPage(
        studentId: 'local',
        loadSnapshot: (_) async {
          if (++reads == 2) throw const FormatException();
          return snapshot(score: reads == 1 ? '86' : '97');
        },
        refresh: (_, _) async {
          requests++;
          return result();
        },
      ),
    );
    await tester.tap(find.text('更新成绩'));
    await tester.pumpAndSettle();
    expect(find.text('86'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    await tester.tap(find.text('重新读取'));
    await tester.pumpAndSettle();
    expect(find.text('97'), findsOneWidget);
    expect(requests, 1);
    expect(reads, 3);
  });

  testWidgets('首次本地读取失败保留更新和重读入口；独立演示不加载本地数据', (tester) async {
    var reads = 0;
    Future<GradeSnapshot> load(String id) async {
      if (++reads == 1) throw const FormatException();
      return snapshot();
    }

    await open(tester, GradesPage(studentId: 'local', loadSnapshot: load));
    expect(find.text('更新成绩'), findsOneWidget);
    await tester.tap(find.text('重新读取'));
    await tester.pumpAndSettle();
    expect(find.text('代数'), findsOneWidget);
    await tester.pumpWidget(
      MaterialApp(
        home: GradesPage(
          key: const ValueKey('demo'),
          studentId: '',
          preview: true,
          loadSnapshot: load,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(find.text('更新成绩'), findsNothing);
    expect(find.text('代数'), findsNothing);
  });
}
