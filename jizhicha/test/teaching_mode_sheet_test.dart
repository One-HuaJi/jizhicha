import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/teaching_mode_sheet.dart';
import 'package:jizhicha/theme.dart';

void main() {
  Future<void> open(
    WidgetTester tester,
    List<TeachingMode?> choices, {
    bool narrow = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = narrow
        ? const Size(280, 430)
        : const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: narrow ? AppTheme.dark : AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(narrow ? 2 : 1)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  choices.add(await chooseTeachingMode(context)),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('自主填写'), findsOneWidget);
    expect(find.text('我帮你填'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('自主填写')).dy,
      lessThan(tester.getTopLeft(find.text('我帮你填')).dy),
    );
    expect(find.textContaining(RegExp('模拟|演练|测试|拟分')), findsNothing);
  }

  testWidgets('主动选择才返回模式，系统返回不默认开启任一模式', (tester) async {
    final choices = <TeachingMode?>[];
    await open(tester, choices);
    expect(choices, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(choices, [null]);
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自主填写'));
    await tester.pumpAndSettle();
    expect(choices, [null, TeachingMode.manual]);
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('深色窄屏双倍字号滚动选择辅助模式，可点击副标题', (tester) async {
    final choices = <TeachingMode?>[];
    await open(tester, choices, narrow: true);
    final assisted = find.textContaining('自动填写并提交');
    await tester.ensureVisible(assisted);
    await tester.pumpAndSettle();
    await tester.tap(assisted);
    await tester.pumpAndSettle();
    expect(choices, [TeachingMode.assisted]);
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
