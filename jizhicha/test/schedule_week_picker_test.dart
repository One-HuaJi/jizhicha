import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/schedule_page.dart';
import 'package:jizhicha/theme.dart';

void main() {
  Finder tile(int week) => find.byKey(ValueKey('schedule-week-$week'));
  int? result;
  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(384, 853),
    double scale = 1,
    int viewed = 15,
    int? current = 15,
    bool historical = false,
    bool dark = false,
  }) async {
    result = null;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? AppTheme.dark : AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showModalBottomSheet<int>(
                  context: context,
                  useSafeArea: true,
                  isScrollControlled: true,
                  showDragHandle: true,
                  constraints: const BoxConstraints(maxWidth: 520),
                  builder: (_) => ScheduleWeekPicker(
                    viewedWeek: viewed,
                    currentWeek: current,
                    tableStart: historical ? null : DateTime(2026, 9, 7),
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('选择周次'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  testWidgets('常规手机四列五行，个位和双位周次等宽，单击立即切换', (tester) async {
    await open(tester);
    expect(find.text('本周 · 12/14–12/20'), findsOneWidget);
    expect(find.text('回到本周'), findsNothing);
    final first = tester.getRect(tile(1));
    expect(first.height, greaterThanOrEqualTo(48));
    expect(first.width, greaterThanOrEqualTo(48));
    for (var week = 1; week <= 20; week++) {
      final rect = tester.getRect(tile(week));
      expect(rect.size, first.size);
      expect(
        rect.left,
        closeTo(first.left + ((week - 1) % 4) * (first.width + 8), .01),
      );
      expect(
        rect.top,
        closeTo(first.top + ((week - 1) ~/ 4) * (first.height + 8), .01),
      );
    }
    await tester.tap(tile(8));
    await tester.pumpAndSettle();
    expect(result, 8);
    expect(find.byType(ScheduleWeekPicker), findsNothing);
  });

  testWidgets('查看周实心、日历周描边，回到本周返回真实周次', (tester) async {
    await open(tester, viewed: 8, dark: true);
    expect(find.text('第8周 · 10/26–11/1'), findsOneWidget);
    Material surface(int n) => tester.widget<Material>(
      find.descendant(of: tile(n), matching: find.byType(Material)),
    );
    expect(surface(8).color, AppTheme.dark.colorScheme.primary);
    expect(
      (surface(15).shape! as RoundedRectangleBorder).side.color,
      AppTheme.dark.colorScheme.primary,
    );
    expect(tester.widget<Semantics>(tile(8)).properties.selected, isTrue);
    expect(tester.widget<Semantics>(tile(15)).properties.selected, isFalse);
    expect(tester.widget<Semantics>(tile(15)).properties.label, contains('本周'));
    await tester.tap(find.text('回到本周'));
    await tester.pumpAndSettle();
    expect(result, 15);
  });

  testWidgets('未知历史学期不显示本周及错误日期，关闭不改选周', (tester) async {
    await open(tester, viewed: 3, current: null, historical: true);
    expect(find.textContaining('本周'), findsNothing);
    expect(find.textContaining('/'), findsNothing);
    expect(tester.widget<Semantics>(tile(3)).properties.selected, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(find.byType(ScheduleWeekPicker), findsNothing);
  });

  for (final (name, size, scale) in [
    ('窄屏放大字体', const Size(320, 568), 2.0),
    ('横屏', const Size(740, 320), 1.0),
    ('横屏放大字体', const Size(640, 300), 2.5),
  ]) {
    testWidgets('$name：不溢出，滚动可选最后一周', (tester) async {
      await open(tester, viewed: 8, size: size, scale: scale);
      expect(tester.getSize(tile(1)).height, greaterThanOrEqualTo(48));
      await tester.scrollUntilVisible(
        tile(20),
        120,
        scrollable: find.descendant(
          of: find.byType(ScheduleWeekPicker),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(tile(20)), tester.getSize(tile(19)));
      await tester.tap(tile(20));
      await tester.pumpAndSettle();
      expect(result, 20);
      expect(tester.takeException(), isNull);
    });
  }
}
