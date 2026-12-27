import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/academic_calendar.dart';
import 'package:jizhicha/app_bootstrap_page.dart';
import 'package:jizhicha/auth_pages.dart';
import 'package:jizhicha/campus_environment.dart';
import 'package:jizhicha/schedule_page.dart';
import 'package:jizhicha/sync_cooldown.dart';
import 'package:jizhicha/vpn_session.dart';

const _current = AcademicCalendar.latestTerm;
const _older = '2025-2026-2';

class _Offline extends VpnSession {
  _Offline() : super(probe: ({required timeout}) async => false);
  @override
  Future<void> syncFromNative() async {}
}

final class _Storage extends IOOverrides {
  @override
  Directory createDirectory(String path) => _Dir(path);
  @override
  File createFile(String path) => _File(path);
}

class _Dir extends Fake implements Directory {
  _Dir(this.path);
  @override
  final String path;
  @override
  Future<bool> exists() async => true;
}

class _File extends Fake implements File {
  _File(this.path);
  @override
  final String path;
  @override
  Future<bool> exists() async =>
      path.endsWith('profile.json') ||
      path.endsWith('grades.json') ||
      path.endsWith('jizhicha_settings.json') ||
      path.endsWith('.html');

  @override
  Future<String> readAsString({Encoding encoding = utf8}) async {
    if (path.endsWith('profile.json')) {
      return jsonEncode({
        'studentId': 'demo',
        'hasGrades': true,
        'scheduleTerms': [_current, _older],
        'savedAt': '2026-09-08T10:20:00',
      });
    }
    if (path.endsWith('grades.json')) {
      return jsonEncode([
        {
          'course': '代数',
          'term': _current,
          'grade': '85',
          'credit': '2',
          'gpa': '3.5',
        },
      ]);
    }
    if (path.endsWith('.html')) {
      final current = base64Url
          .encode(utf8.encode(_current))
          .replaceAll('=', '');
      final course = path.endsWith('$current.html') ? '示例课程甲' : '示例课程乙';
      return '''
<table id="timetable">
<tr><th>节次/星期</th><th>周一</th><th>周二</th><th>周三</th><th>周四</th><th>周五</th><th>周六</th><th>周日</th></tr>
<tr><td>第一大节 (01,02小节)</td>
<td><div class="kbcontent"><span>$course</span><br><font title="周次(节次)">1-20周</font></div></td>
<td></td><td></td><td></td><td></td><td></td><td></td></tr>
</table>''';
    }
    final now = DateTime.now();
    final monday = DateTime(now.year, now.month, now.day - now.weekday + 1);
    return jsonEncode({
      '_v': 7,
      'filterByWeek': false,
      'captchaOcrEnabled': false,
      'updateCheckDisabled': true,
      'semesterStartDate': monday.toIso8601String().substring(0, 10),
    });
  }
}

Future<void> _show(
  WidgetTester tester, {
  double width = 390,
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 600);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: const SchedulePage(studentId: 'demo'),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final previous = IOOverrides.current;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUpAll(() {
    IOOverrides.global = _Storage();
    messenger.setMockMethodCallHandler(channel, (_) async => '/fixture');
    FlutterSecureStorage.setMockInitialValues({});
    final old = campusEnvironment.session;
    campusEnvironment.session = _Offline();
    old.dispose();
  });
  tearDownAll(() {
    campusEnvironment.dispose();
    IOOverrides.global = previous;
    messenger.setMockMethodCallHandler(channel, null);
  });

  testWidgets(
    'Linux 无凭据可进入主页、选择本地缓存、查看课表和 GPA，并使用离线工具',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 760);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: AppBootstrapPage()));
      await tester.pumpAndSettle();
      expect(find.byType(VpnSetupPage), findsNothing);
      await _tap(tester, find.text('离线模式 · 点击选择本地账号'));
      await tester.enterText(find.byType(TextField), 'demo');
      await _tap(tester, find.text('查看'));
      expect(find.text('示例课程甲'), findsOneWidget);
      await _tap(tester, find.text('成绩'));
      expect(find.text('平均绩点 GPA'), findsOneWidget);
      expect(find.text('3.50'), findsOneWidget);
      await _tap(tester, find.text('更多'));
      await _tap(tester, find.text('体测计算器'));
      expect(find.text('体测成绩计算器'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _tap(tester, find.text('综测计算器'));
      expect(find.text('综测计算器'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('手机周次和操作在同一行；选择学期、导出与更新范围互不干扰', (tester) async {
    await _show(tester);
    expect(find.text('示例课程甲'), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    final week = tester.getCenter(find.byTooltip('切换查看周次'));
    final action = tester.getCenter(find.text('课表操作'));
    expect((week.dy - action.dy).abs(), lessThan(3));
    await _tap(tester, find.text('课表操作'));
    expect(find.text('查看学期'), findsOneWidget);
    expect(find.text('更新范围'), findsOneWidget);
    expect(find.byType(DropdownButton<int>), findsNothing);
    final fields = find.byType(DropdownButtonFormField<String>);
    expect(fields, findsNWidgets(2));
    expect(tester.getRect(fields.first).left, tester.getRect(fields.last).left);
    await _tap(tester, fields.last);
    await _tap(tester, find.text('所有已知学期').last);
    await _tap(tester, fields.first);
    await _tap(tester, find.text(_older).last);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('示例课程乙'), findsOneWidget);
    await _tap(tester, find.text('课表操作'));
    expect(find.text('所有已知学期'), findsOneWidget);
    await _tap(tester, find.text('导出课表'));
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('选择课表导出格式'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('示例课程乙'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('窄屏大字号可滚动操作、关闭及折叠，不会堆叠面板', (tester) async {
    await _show(tester, width: 320, scale: 2);
    await _tap(tester, find.byTooltip('课表操作'));
    expect(find.byType(BottomSheet), findsOneWidget);
    await tester.ensureVisible(find.text('更新'));
    await tester.pumpAndSettle();
    expect(find.text('更新').hitTestable(), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('更新')).dy,
      greaterThan(tester.getTopLeft(find.text('导出课表')).dy),
    );
    await _tap(tester, find.byTooltip('关闭课表操作'));
    await _tap(tester, find.text('收起'));
    expect(find.byTooltip('课表操作'), findsNothing);
    await _tap(tester, find.text('展开'));
    expect(find.byTooltip('课表操作'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('更新结束面板后才打开登录页，返回保留更新范围，冷却时不能重复操作', (tester) async {
    await _show(tester);
    await _tap(tester, find.text('课表操作'));
    await _tap(tester, find.byType(DropdownButtonFormField<String>).last);
    await _tap(tester, find.text('所有已知学期').last);
    await _tap(tester, find.text('更新'));
    final login = tester.widget<VpnSetupPage>(find.byType(VpnSetupPage));
    expect(login.fetchAllSchedules, isTrue);
    expect(login.syncGrades, isFalse);
    expect(login.scheduleTerm, isNull);
    expect(find.byType(BottomSheet, skipOffstage: false), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tap(tester, find.text('课表操作'));
    expect(find.text('所有已知学期'), findsOneWidget);
    late Timer timer;
    runZoned(
      () => dataSyncCooldown.tryStartAll([SyncResource.schedule]),
      zoneSpecification: ZoneSpecification(
        createPeriodicTimer: (self, parent, zone, duration, callback) =>
            timer = parent.createPeriodicTimer(zone, duration, callback),
      ),
    );
    try {
      await tester.pump();
      final update = find.textContaining('更新 (');
      expect(update, findsOneWidget);
      await tester.tap(update);
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(VpnSetupPage), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      timer.cancel();
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
