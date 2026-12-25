import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/teaching_evaluation_plan.dart';
import 'package:jizhicha/teaching_plan_store.dart';
import 'package:jizhicha/teaching_rehearsal.dart';
import 'package:jizhicha/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(420, 940),
    double scale = 1,
    String id = 'alpha',
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                for (final user in [id, 'beta'])
                  TextButton(
                    onPressed: () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => TeachingRehearsalPage(studentId: user),
                      ),
                    ),
                    child: Text('打开$user'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tap(tester, find.text('打开$id'));
  }

  List<String> parts(WidgetTester tester) => tester
      .widgetList<Text>(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.textContaining(RegExp(r'^\d+ / \d+$')),
        ),
      )
      .map((t) => t.data!)
      .toList();

  testWidgets('示例走完 19 门，分项有序且合计准确，重开再演练保持同一份扣分', (tester) async {
    await open(tester);
    expect(find.text('19 门虚构课程'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tap(tester, find.text('使用示例'));
    expect(find.text('优秀 6 / 6 · 良好 13'), findsOneWidget);
    await tap(tester, find.text('一键演练'));
    expect(find.text('演练完成 · 19 门已核对'), findsOneWidget);
    expect(find.text('方案已保存'), findsOneWidget);
    await tap(tester, find.text('星图绘制'));
    expect(find.text('满分理由：该教师尽职尽责，完全符合满分'), findsOneWidget);
    expect(find.text('末尾评价：-'), findsOneWidget);
    expect(parts(tester).take(4), ['10 / 10', '5 / 5', '10 / 10', '5 / 5']);
    await back(tester);
    await tap(tester, find.text('深空摄影'));
    expect(find.text('示例教师 05 · 合计 99 分'), findsOneWidget);
    expect(find.textContaining('满分理由：'), findsNothing);
    await back(tester);
    await tap(tester, find.text('光帆原理'));
    final first = parts(tester);
    expect(first, hasLength(14));
    expect(
      first.map((s) => int.parse(s.split(' / ').first)).reduce((a, b) => a + b),
      89,
    );
    await back(tester);
    await tap(tester, find.text('再次演练'));
    await back(tester);
    await tap(tester, find.text('打开alpha'));
    expect(find.text('优秀 6 / 6 · 良好 13'), findsOneWidget);
    expect(find.text('方案已保存'), findsOneWidget);
    await tap(tester, find.text('一键演练'));
    await tap(tester, find.text('光帆原理'));
    expect(parts(tester), first);
  });

  testWidgets('手选 99、未满名额、补齐示例、改评语与重跑，草稿不被静默覆盖', (tester) async {
    await open(tester);
    await tap(tester, find.text('编辑方案'));
    await tap(tester, find.byType(Checkbox).first);
    await tap(tester, find.text('99 分').hitTestable().first);
    await tap(tester, find.text('核对清单'));
    await tap(tester, find.text('保存并演练'));
    expect(find.text('还需选择 5 个优秀'), findsOneWidget);
    await back(tester);
    await back(tester);
    expect(find.text('优秀 1 / 6 · 良好 18'), findsOneWidget);
    await back(tester);
    await tap(tester, find.text('继续编辑'));
    expect(find.text('方案未保存'), findsOneWidget);
    await back(tester);
    await tap(tester, find.text('保存并退出'));
    await tap(tester, find.text('打开alpha'));
    expect(find.text('优秀 1 / 6 · 良好 18'), findsOneWidget);
    await tap(tester, find.text('补齐示例'));
    await tap(tester, find.text('月面地貌'));
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, '案例充分');
    await tester.enterText(fields.last, '节奏合适');
    await tap(tester, find.text('保存'));
    await tap(tester, find.text('编辑方案'));
    await tap(tester, find.text('核对清单'));
    await tap(tester, find.text('保存并演练'));
    await tap(tester, find.text('星图绘制'));
    expect(find.text('示例教师 01 · 合计 99 分'), findsOneWidget);
    await back(tester);
    await tap(tester, find.text('月面地貌'));
    expect(find.text('满分理由：案例充分'), findsOneWidget);
    expect(find.text('末尾评价：节奏合适'), findsOneWidget);
    await back(tester);
    await tap(tester, find.text('编辑方案'));
    await tap(tester, find.text('100 分').hitTestable().first);
    await back(tester);
    expect(find.text('方案未保存'), findsOneWidget);
    expect(find.text('演练完成 · 19 门已核对'), findsNothing);
    await tap(tester, find.text('一键演练'));
    await tap(tester, find.text('星图绘制'));
    expect(find.text('示例教师 01 · 合计 100 分'), findsOneWidget);
  });

  testWidgets('重置需要确认，账号与非演练方案相互隔离', (tester) async {
    final store = TeachingPlanStore(studentId: 'alpha', term: 'term-one');
    final original = TeachingEvaluationPlan([
      const TeachingSurvey(id: 'course', teacher: '教师', course: '课程'),
    ]);
    await store.save(original, seed: 82);
    await open(tester);
    await tap(tester, find.text('使用示例'));
    await tap(tester, find.byTooltip('保存草稿'));
    await back(tester);
    await tap(tester, find.text('打开beta'));
    expect(find.text('优秀 0 / 6 · 良好 19'), findsOneWidget);
    await tap(tester, find.text('使用示例'));
    await tap(tester, find.text('一键演练'));
    await back(tester);
    await tap(tester, find.text('打开alpha'));
    await tap(tester, find.byTooltip('重置'));
    await tap(tester, find.text('取消'));
    expect(find.text('优秀 6 / 6 · 良好 13'), findsOneWidget);
    await tap(tester, find.byTooltip('重置'));
    await tap(tester, find.text('重置'));
    expect(find.text('优秀 0 / 6 · 良好 19'), findsOneWidget);
    await back(tester);
    await tap(tester, find.text('打开alpha'));
    expect(find.text('方案已保存'), findsNothing);
    await back(tester);
    await tap(tester, find.text('打开beta'));
    expect(find.text('优秀 6 / 6 · 良好 13'), findsOneWidget);
    expect(await store.restore(original), 82);
  });

  testWidgets('窄屏大字游客可演练、检查分项和放弃修改，不共享草稿', (tester) async {
    await open(tester, id: '', size: const Size(320, 568), scale: 1.7);
    expect(find.text('仅本次演练'), findsOneWidget);
    await tap(tester, find.text('使用示例'));
    await tap(tester, find.text('一键演练'));
    await tap(tester, find.text('星图绘制'));
    expect(find.text('1. 课程目标'), findsOneWidget);
    await back(tester);
    await back(tester);
    expect(find.text('保存并退出'), findsNothing);
    await tap(tester, find.text('放弃修改'));
    await tap(tester, find.text('打开'));
    expect(find.text('优秀 0 / 6 · 良好 19'), findsOneWidget);
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
  });

  testWidgets('窄屏双倍字号可从编辑面板保存并演练，能滚动核对最后一门和最后一项', (tester) async {
    await open(tester, size: const Size(320, 568), scale: 2);
    await tap(tester, find.text('使用示例'));
    await tap(tester, find.text('编辑方案'));
    await tap(tester, find.text('核对清单'));
    await tap(tester, find.text('保存并演练'));
    expect(find.text('演练完成 · 19 门已核对'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('银河漫游史'), 240);
    await tester.pumpAndSettle();
    await tap(tester, find.text('银河漫游史'));
    await tester.scrollUntilVisible(
      find.text('14. 资源分享'),
      180,
      scrollable: find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.text('14. 资源分享').hitTestable(), findsOneWidget);
    await back(tester);
    await back(tester);
    expect(find.text('打开alpha'), findsOneWidget);
  });
}
