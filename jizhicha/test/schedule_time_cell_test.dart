import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/schedule/schedule_fit_layout.dart';
import 'package:jizhicha/schedule/schedule_time_cell.dart';
import 'package:jizhicha/schedule_time.dart';

void main() {
  Future<void> pumpCell(
    WidgetTester tester, {
    required bool narrow,
    required double? height,
    double scale = 1,
    bool peak = false,
  }) async {
    final plan = height == null
        ? null
        : ScheduleFitLayout.plan(
            enabled: true,
            availableHeight:
                height * 5 +
                ScheduleFitLayout.headerRowHeight * scale +
                5 * ScheduleFitLayout.separatorThickness,
            dataRows: 5,
            narrow: narrow,
            outerTextScale: scale,
          );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: SingleChildScrollView(
              child: SizedBox(
                width: narrow ? 34 : 96,
                child: ScheduleTimeCell(
                  time: peak ? '第二大节 (03,04小节)' : '第一大节 (01,02小节)',
                  mode: ScheduleTimeMode.springAutumnWinter,
                  peakShift: peak,
                  isNarrow: narrow,
                  plan: plan,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  }

  testWidgets('桌面 82px 高的节次格仍显示两个完整区间', (tester) async {
    await pumpCell(tester, narrow: false, height: 82);
    expect(find.text('第一大节'), findsOneWidget);
    expect(find.text('08:20–09:05\n09:15–10:00'), findsOneWidget);
  });

  testWidgets('手机窄列保留四个时刻，关闭一屏显示后自然撑高', (tester) async {
    for (final height in <double?>[56, null]) {
      await pumpCell(tester, narrow: true, height: height);
      expect(find.text('08:20\n09:05\n09:15\n10:00'), findsOneWidget);
    }
  });

  testWidgets('放大字体且显示错峰提示时，节次格不溢出', (tester) async {
    for (final narrow in [false, true]) {
      for (final height in [34.0, 50.0, 82.0, 120.0]) {
        await pumpCell(
          tester,
          narrow: narrow,
          height: height,
          scale: 1.3,
          peak: true,
        );
      }
      expect(find.text('错峰'), findsOneWidget);
    }
  });
}
