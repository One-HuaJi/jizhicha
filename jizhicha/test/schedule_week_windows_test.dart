import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/academic_calendar.dart';
import 'package:jizhicha/campus_environment.dart';
import 'package:jizhicha/common.dart';
import 'package:jizhicha/schedule_page.dart';
import 'package:jizhicha/home_page.dart';

// 在内存中模拟 Windows 的设置目录，不访问宿主机的账户、课表或设置。
final class _TestStorage extends IOOverrides {
  @override
  File createFile(String path) => _MemoryFile(path);

  @override
  Directory createDirectory(String path) => _MemoryDirectory(path);
}

class _MemoryDirectory extends Fake implements Directory {
  _MemoryDirectory(this.path);
  @override
  final String path;

  @override
  Future<bool> exists() async => true;
}

class _MemoryFile extends Fake implements File {
  _MemoryFile(this.path);
  @override
  final String path;

  @override
  Future<bool> exists() async =>
      path.endsWith('jizhicha_settings.json') ||
      path.endsWith('jizhicha_schedule_cache.json') ||
      path.endsWith('jizhicha_campus_keep_alive.json');

  @override
  Future<String> readAsString({Encoding encoding = utf8}) async {
    if (path.endsWith('keep_alive.json')) return '{"keepAlive":false}';
    if (path.endsWith('jizhicha_schedule_cache.json')) {
      final courses = [
        for (final (name, day, weeks) in [
          ('示例课程甲', '周一', '1-6'),
          ('示例课程乙', '周一', '7-12'),
          ('示例课程丙', '周二', '1-10'),
          ('示例课程丁', '周二', '3-8'),
          ('示例课程戊', '周三', '1-16'),
        ])
          {
            'name': name,
            'day': day,
            'time': '第一大节 (01,02小节)',
            'teacher': '示例教师',
            'room': '示例楼901',
            'weeks': weeks,
          },
      ];
      return jsonEncode({
        'accounts': {
          'demo': {
            'term': AcademicCalendar.latestTerm,
            'studentId': 'demo',
            'courses': courses,
          },
        },
      });
    }
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day - now.weekday + 1 - 21);
    return jsonEncode({
      '_v': 7,
      'currentWeek': 17,
      'filterByWeek': false,
      'semesterStartDate': start.toIso8601String().substring(0, 10),
    });
  }
}

void main() {
  testWidgets('Windows 小窗口保留课表头，手动浏览不改变本周进度，安卓窄横屏只显示表格', (tester) async {
    final original = IOOverrides.current;
    IOOverrides.global = _TestStorage();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 490);
    Widget app(TargetPlatform platform) => MaterialApp(
      theme: ThemeData(platform: platform),
      home: const SchedulePage(studentId: 'demo'),
    );
    try {
      await tester.pumpWidget(app(TargetPlatform.windows));
      await tester.pumpAndSettle();
      expect(find.text('本周第 4 周'), findsOneWidget);
      expect(find.text('共 20 周'), findsOneWidget);
      expect(find.text('示例课程甲'), findsOneWidget);
      expect(find.text('示例课程乙'), findsOneWidget);
      expect(find.text('1-16周'), findsOneWidget);
      expect(find.text('示例楼901'), findsWidgets);
      expect(find.text('@示例教师'), findsWidgets);
      expect(find.text('2 门冲突'), findsOneWidget);
      await tester.tap(find.text('2 门冲突'));
      await tester.pumpAndSettle();
      expect(find.text('课程冲突'), findsOneWidget);
      expect(find.textContaining('示例课程丙'), findsWidgets);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      expect(find.text('收起'), findsOneWidget);
      await tester.tap(find.text('收起'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('本周第 4 周'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('schedule-week-8')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('展开'));
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      notifyAppSettingsChanged();
      await tester.pumpAndSettle();
      expect(find.text('本周第 4 周 · 查看第 8 周'), findsOneWidget);
      final progress = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(progress.value, 4 / 20);
      await tester.tap(find.text('回到本周'));
      await tester.pumpAndSettle();
      expect(find.text('本周第 4 周'), findsOneWidget);
      tester.view.physicalSize = const Size(580, 350);
      await tester.pumpAndSettle();
      expect(find.text('收起'), findsOneWidget);
      await tester.pumpWidget(app(TargetPlatform.android));
      await tester.pumpAndSettle();
      expect(find.text('收起'), findsNothing);
      tester.view.physicalSize = const Size(350, 580);
      await tester.pumpAndSettle();
      expect(find.text('收起'), findsOneWidget);
      expect(find.text('本周第 4 周'), findsOneWidget);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(1008, 721);
      await tester.pumpWidget(
        const MaterialApp(home: HomePage(studentId: 'demo')),
      );
      await tester.pumpAndSettle();
      expect(find.text('示例课程甲'), findsOneWidget);
      expect(find.textContaining('账号 demo'), findsWidgets);
      expect(find.text('高等数学'), findsNothing);
      final beforeSwitch = tester.state(find.byType(SchedulePage));
      await tester.tap(find.text('更多'));
      await tester.pumpAndSettle();
      expect(find.text('校园地图'), findsOneWidget);
      expect(find.byType(SchedulePage), findsNothing);
      expect(
        tester.state(find.byType(SchedulePage, skipOffstage: false)),
        same(beforeSwitch),
      );
      await tester.tap(find.text('课表'));
      await tester.pumpAndSettle();
      expect(find.text('示例课程甲'), findsOneWidget);
      expect(tester.state(find.byType(SchedulePage)), same(beforeSwitch));
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      campusEnvironment.dispose();
      IOOverrides.global = original;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  }, skip: !Platform.isWindows);
}
