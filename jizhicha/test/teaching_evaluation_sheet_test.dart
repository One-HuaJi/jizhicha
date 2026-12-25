import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/teaching_evaluation_plan.dart';
import 'package:jizhicha/teaching_evaluation_sheet.dart';
import 'package:jizhicha/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const first = TeachingSurvey(id: 'q1', teacher: '教师甲', course: '课程一');
  const next = TeachingSurvey(id: 'q2', teacher: '教师甲', course: '课程二');
  const last = TeachingSurvey(id: 'q3', teacher: '教师乙', course: '课程三');
  const surveys = [first, next, last];
  const reviewTitle = '拟分清单';
  final copied = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    copied.clear();
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
  });
  tearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> open(
    WidgetTester tester,
    TeachingEvaluationPlan plan, {
    Size size = const Size(390, 844),
    double scale = 1,
    bool dark = false,
    Future<String?> Function()? apply,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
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
              onPressed: () =>
                  showTeachingEvaluationSheet(context, plan, apply: apply),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, find.text('打开'));
  }

  Future<void> embed(
    WidgetTester tester,
    TeachingEvaluationPlan plan,
    Future<String?> Function() apply, {
    Size size = const Size(390, 844),
    double scale = 1,
    ValueNotifier<bool>? progress,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final panel = TeachingSelectionPanel(plan: plan, apply: apply);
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
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('辅助填写')),
                    body: progress == null
                        ? panel
                        : ValueListenableBuilder<bool>(
                            valueListenable: progress,
                            builder: (_, running, child) =>
                                running ? const Text('父页进度') : child!,
                            child: panel,
                          ),
                  ),
                ),
              ),
              child: const Text('进入辅助页'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, find.text('进入辅助页'));
  }

  testWidgets('内嵌选择：父页保留单一标题，满额后可直接填写且成功不退出父页', (tester) async {
    final plan = TeachingEvaluationPlan(surveys, remainingExcellent: 2);
    var calls = 0;
    await embed(tester, plan, () async {
      calls++;
      return null;
    });
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byType(SliverAppBar), findsNothing);
    expect(find.byType(DraggableScrollableSheet), findsNothing);
    expect(find.byTooltip('关闭'), findsNothing);
    expect(find.text('优秀 0 / 2'), findsOneWidget);
    expect(find.text('还可选 2 人'), findsOneWidget);
    expect(find.text('其余为良好 · 89 分'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tap(tester, find.text('通用评语'));
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, '重视课堂讨论');
    await tester.enterText(fields.last, '课堂内容有条理');
    await tap(tester, find.text('保存'));
    await tap(tester, find.text('课程一'));
    expect(find.text('还可选 1 人'), findsOneWidget);
    await tap(tester, find.text('99 分'));
    await tap(tester, find.text('课程二'));
    expect(find.text('优秀 2 / 2'), findsOneWidget);
    expect(find.text('还可选 0 人'), findsOneWidget);
    expect(
      tester.widget<Checkbox>(find.byType(Checkbox).last).onChanged,
      isNull,
    );
    await tap(tester, find.byTooltip('编辑教师甲 · 课程二'));
    await tester.enterText(fields.first, '指导细致');
    await tap(tester, find.text('保存'));
    expect(plan.entries.map((e) => e.score), [99, 100, 89]);
    expect(plan.entryFor(next.id).fullScoreReason, '指导细致');
    expect(plan.entryFor(first.id).comment, '课堂内容有条理');
    await tap(tester, find.text('一键填写'));
    expect(calls, 1);
    expect(find.text('辅助填写'), findsOneWidget);
    expect(find.text('进入辅助页'), findsNothing);
    expect(find.byType(TeachingSelectionPanel), findsOneWidget);
    expect(find.text('填写中'), findsNothing);
    expect(copied, isEmpty);
  });

  testWidgets('内嵌选择：窄屏大字号可滚动长名单、编辑和重试，错误不遮挡按钮', (tester) async {
    final plan = TeachingEvaluationPlan([
      for (var i = 1; i <= 19; i++)
        TeachingSurvey(id: 'demo$i', teacher: '任课教师 $i', course: '课程 $i'),
    ], remainingExcellent: 1);
    var calls = 0;
    await embed(
      tester,
      plan,
      () async => ++calls == 1 ? '请重新读取完整教师名单。' * 8 : null,
      size: const Size(320, 568),
      scale: 2,
    );
    final target = find.text('课程 19');
    await tester.scrollUntilVisible(
      target,
      150,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.text('优秀 0 / 1').hitTestable(), findsOneWidget);
    await tap(tester, target);
    await tester.ensureVisible(find.text('99 分'));
    await tester.pumpAndSettle();
    await tap(tester, find.text('99 分'));
    await tester.ensureVisible(find.byTooltip('编辑任课教师 19 · 课程 19'));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('编辑任课教师 19 · 课程 19'));
    await tap(tester, find.text('取消'));
    await tap(tester, find.text('一键填写'));
    expect(find.textContaining('请重新读取完整教师名单。'), findsOneWidget);
    expect(find.text('一键填写').hitTestable(), findsOneWidget);
    expect(plan.scoreFor('demo19'), 99);
    await tap(tester, find.text('一键填写'));
    expect(calls, 2);
    expect(find.textContaining('请重新读取完整教师名单。'), findsNothing);
    expect(find.byType(TeachingSelectionPanel), findsOneWidget);
  });

  testWidgets('内嵌选择：父页进入进度视图后，延迟返回的成功或错误均不改动父页', (tester) async {
    final progress = ValueNotifier(false);
    addTearDown(progress.dispose);
    final plan = TeachingEvaluationPlan(surveys, remainingExcellent: 0);
    var result = Completer<String?>();
    var calls = 0;
    await embed(tester, plan, () {
      calls++;
      progress.value = true;
      return result.future;
    }, progress: progress);
    for (final message in [null, '过期错误']) {
      result = Completer<String?>();
      await tester.tap(find.text('一键填写'));
      await tester.tap(find.text('一键填写'));
      await tester.pumpAndSettle();
      expect(find.byType(TeachingSelectionPanel), findsNothing);
      expect(find.text('父页进度'), findsOneWidget);
      result.complete(message);
      await tester.pumpAndSettle();
      expect(find.text('父页进度'), findsOneWidget);
      expect(find.text('过期错误'), findsNothing);
      expect(find.text('进入辅助页'), findsNothing);
      expect(tester.takeException(), isNull);
      progress.value = false;
      await tester.pumpAndSettle();
    }
    expect(calls, 2);
  });

  testWidgets('同一教师按课程勾选，满额可改分、取消和重选，重新打开保留选择', (tester) async {
    final plan = TeachingEvaluationPlan(surveys, remainingExcellent: 1);
    await open(tester, plan);
    expect(find.text('优秀 0 / 1'), findsOneWidget);
    expect(find.text('89 分'), findsNWidgets(3));
    await tap(tester, find.text('课程二'));
    expect(plan.scoreFor('q2'), 100);
    expect(find.text('优秀 1 / 1'), findsOneWidget);
    expect(
      tester.widget<Checkbox>(find.byType(Checkbox).first).onChanged,
      isNull,
    );
    await tap(tester, find.text('99 分'));
    expect(plan.scoreFor('q2'), 99);
    await tap(tester, find.byType(Checkbox).at(1));
    expect(plan.scoreFor('q2'), 89);
    await tap(tester, find.byType(Checkbox).first);
    expect(plan.scoreFor('q1'), 100);
    await tap(tester, find.byTooltip('关闭'));
    await tap(tester, find.text('打开'));
    expect(find.text('优秀 1 / 1'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byType(Checkbox).first).value, isTrue);
    expect(copied, isEmpty);
  });

  testWidgets('直接填写：同屏勾选、分数和通用及个人评语，满额后才能执行', (tester) async {
    final plan = TeachingEvaluationPlan(surveys, remainingExcellent: 2);
    var calls = 0;
    await open(
      tester,
      plan,
      apply: () async {
        calls++;
        return null;
      },
    );
    for (final text in ['核对清单', '拟分清单', '统一修改', '保存并演练', '保存并核对']) {
      expect(find.text(text), findsNothing);
    }
    expect(find.byIcon(Icons.copy_outlined), findsNothing);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tap(tester, find.text('还需选择 2 个优秀'));
    expect(calls, 0);
    await tap(tester, find.text('通用评语'));
    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(2));
    await tester.enterText(fields.first, '注重实践');
    await tester.enterText(fields.last, '课件清晰');
    await tap(tester, find.text('保存'));
    await tap(tester, find.text('课程一'));
    expect(plan.scoreFor(first.id), 100);
    expect(find.text('还需选择 1 个优秀'), findsOneWidget);
    await tap(tester, find.text('99 分'));
    await tap(tester, find.text('课程二'));
    expect(plan.entries.map((e) => e.score), [99, 100, 89]);
    await tap(tester, find.byTooltip('编辑教师甲 · 课程二'));
    await tester.enterText(fields.first, '实验指导细致');
    await tap(tester, find.text('保存'));
    await tap(tester, find.byTooltip('编辑教师乙 · 课程三'));
    expect(fields, findsOneWidget);
    await tester.enterText(fields.first, '希望增加答疑');
    await tap(tester, find.text('保存'));
    expect(plan.entryFor(next.id).fullScoreReason, '实验指导细致');
    expect(plan.entryFor(last.id).comment, '希望增加答疑');
    expect(plan.entryFor(first.id).comment, '课件清晰');
    expect(plan.entries.map((e) => e.score), [99, 100, 89]);
    await tap(tester, find.text('一键填写'));
    expect(calls, 1);
    expect(find.byType(DraggableScrollableSheet), findsNothing);
    expect(copied, isEmpty);
  });

  testWidgets('直接填写：异步阻止双点、关闭、返回与改分，失败保留选择可重试', (tester) async {
    final plan = TeachingEvaluationPlan(surveys, remainingExcellent: 1)
      ..setExcellent(first.id, true);
    final result = Completer<String?>();
    var calls = 0;
    await open(
      tester,
      plan,
      apply: () async {
        calls++;
        if (calls == 1) return result.future;
        if (calls == 2) throw StateError('internal');
        return null;
      },
    );
    await tester.tap(find.text('一键填写'));
    await tester.tap(find.text('一键填写'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('填写中'), findsOneWidget);
    expect(
      tester.widget<Checkbox>(find.byType(Checkbox).first).onChanged,
      isNull,
    );
    expect(
      tester
          .widget<SegmentedButton<int>>(find.byType(SegmentedButton<int>))
          .onSelectionChanged,
      isNull,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('填写中'), findsOneWidget);
    result.complete('名额已变化');
    await tester.pumpAndSettle();
    expect(find.text('名额已变化'), findsOneWidget);
    expect(plan.scoreFor(first.id), 100);
    await tap(tester, find.text('99 分'));
    expect(find.text('名额已变化'), findsNothing);
    await tap(tester, find.text('一键填写'));
    expect(find.text('填写失败，请重试'), findsOneWidget);
    expect(plan.scoreFor(first.id), 99);
    await tap(tester, find.text('一键填写'));
    expect(calls, 3);
    expect(find.byType(DraggableScrollableSheet), findsNothing);
  });

  testWidgets('直接填写：未知名额或空名单不可执行，零名额不需勾选', (tester) async {
    var calls = 0;
    Future<String?> apply() async {
      calls++;
      return null;
    }

    for (final plan in [
      TeachingEvaluationPlan(surveys),
      TeachingEvaluationPlan([], remainingExcellent: 0),
    ]) {
      await open(tester, plan, apply: apply);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tap(tester, find.byTooltip('关闭'));
    }
    expect(calls, 0);
    final plan = TeachingEvaluationPlan(surveys, remainingExcellent: 0);
    await open(tester, plan, apply: apply);
    await tap(tester, find.text('一键填写'));
    expect(calls, 1);
    expect(plan.entries.map((e) => e.score), everyElement(89));
  });

  testWidgets('直接填写：320 宽双倍字号可勾选、调分、编辑和显示长错误', (tester) async {
    final plan = TeachingEvaluationPlan(surveys, remainingExcellent: 1);
    await open(
      tester,
      plan,
      size: const Size(320, 568),
      scale: 2,
      dark: true,
      apply: () async => '请返回重新读取教师名单。' * 10,
    );
    await tester.ensureVisible(find.text('课程一'));
    await tester.pumpAndSettle();
    await tap(tester, find.text('课程一'));
    await tester.ensureVisible(find.text('99 分'));
    await tester.pumpAndSettle();
    await tap(tester, find.text('99 分'));
    await tester.ensureVisible(find.byTooltip('编辑教师甲 · 课程一'));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('编辑教师甲 · 课程一'));
    await tap(tester, find.text('取消'));
    await tap(tester, find.text('一键填写'));
    expect(find.textContaining('请返回重新读取教师名单。'), findsOneWidget);
    expect(find.text('一键填写').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('分数分组预览，只有点击复制才写入理由和末尾评价，支持返回修改和关闭', (tester) async {
    final plan = TeachingEvaluationPlan(surveys, remainingExcellent: 2)
      ..setExcellent('q1', true)
      ..setExcellent('q2', true, score: 99);
    await open(tester, plan);
    await tap(tester, find.text('核对清单'));
    expect(find.text(reviewTitle), findsOneWidget);
    expect(find.byType(Checkbox), findsNothing);
    for (final score in [100, 99, 89]) {
      expect(find.text('$score 分 · 1 份'), findsOneWidget);
    }
    expect(copied, isEmpty);
    await tap(tester, find.byTooltip('复制满分理由'));
    await tap(tester, find.byTooltip('复制末尾评价'));
    expect(copied, ['该教师尽职尽责，完全符合满分', '-']);
    await tap(tester, find.text('返回修改'));
    await tap(tester, find.text('课程一'));
    await tap(tester, find.text('核对清单'));
    expect(find.text('89 分 · 2 份'), findsOneWidget);
    expect(find.byTooltip('复制满分理由'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('核对清单'), findsOneWidget);
    await tap(tester, find.text('核对清单'));
    await tap(tester, find.byTooltip('关闭'));
    expect(find.text(reviewTitle), findsNothing);
    expect(find.byType(DraggableScrollableSheet), findsNothing);
    expect(copied, hasLength(2));
  });

  testWidgets('通用评语可改，两门课可分别写，复制取当前值，单独修改可恢复', (tester) async {
    final plan = TeachingEvaluationPlan(surveys, remainingExcellent: 2)
      ..setExcellent('q1', true)
      ..setExcellent('q2', true, score: 99);
    await open(tester, plan);
    await tap(tester, find.text('核对清单'));
    await tap(tester, find.text('统一修改'));
    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(2));
    await tester.enterText(fields.first, '讲解清晰，答疑认真');
    await tester.enterText(fields.last, '课堂节奏合适');
    await tap(tester, find.text('保存'));
    expect(plan.defaultFullScoreReason, '讲解清晰，答疑认真');
    expect(plan.entries.map((e) => e.comment), everyElement('课堂节奏合适'));
    await tap(tester, find.byTooltip('复制满分理由'));
    await tap(tester, find.byTooltip('复制末尾评价'));
    expect(copied, ['讲解清晰，答疑认真', '课堂节奏合适']);
    await tap(tester, find.text('课程一'));
    await tester.enterText(fields.first, '课后反馈及时');
    await tester.enterText(fields.last, '希望增加讨论时间');
    await tap(tester, find.text('保存'));
    expect(plan.entryFor('q1').fullScoreReason, '课后反馈及时');
    expect(plan.entryFor('q1').comment, '希望增加讨论时间');
    expect(plan.entryFor('q2').comment, '课堂节奏合适');
    await tester.ensureVisible(find.text('课程二'));
    await tester.pumpAndSettle();
    await tap(tester, find.text('课程二'));
    expect(fields, findsOneWidget);
    await tester.enterText(fields.first, '未保存的修改');
    await tap(tester, find.text('取消'));
    expect(plan.entryFor('q2').comment, '课堂节奏合适');
    await tester.ensureVisible(find.text('课程一'));
    await tester.pumpAndSettle();
    await tap(tester, find.text('课程一'));
    await tap(tester, find.text('使用通用评语'));
    expect(plan.hasCustomReview('q1'), isFalse);
    expect(plan.entryFor('q1').comment, '课堂节奏合适');
    expect(plan.entryFor('q1').fullScoreReason, '讲解清晰，答疑认真');
  });

  testWidgets('评语编辑拒绝空白，末尾最多 300 字，关闭重开保留修改', (tester) async {
    final plan = TeachingEvaluationPlan(surveys, remainingExcellent: 1)
      ..setExcellent('q1', true);
    await open(tester, plan);
    await tap(tester, find.text('核对清单'));
    await tap(tester, find.text('末尾评价'));
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, ' ');
    await tester.enterText(fields.last, '  ');
    await tap(tester, find.text('保存'));
    expect(find.text('请填写满分理由'), findsOneWidget);
    expect(find.text('请填写末尾评价'), findsOneWidget);
    expect(plan.defaultComment, '-');
    await tester.enterText(fields.first, '教学认真');
    await tester.enterText(fields.last, '课' * 301);
    await tap(tester, find.text('保存'));
    expect(plan.defaultComment, '课' * 300);
    await tap(tester, find.byTooltip('关闭'));
    await tap(tester, find.text('打开'));
    await tap(tester, find.text('核对清单'));
    expect(find.text('教学认真'), findsOneWidget);
    expect(find.text('课' * 300), findsOneWidget);
  });

  testWidgets('名额未知时不能选优秀，完全没待评问卷时不提供空清单', (tester) async {
    await open(tester, TeachingEvaluationPlan(surveys));
    expect(find.text('未读取到优秀名额'), findsOneWidget);
    expect(
      tester.widget<Checkbox>(find.byType(Checkbox).first).onChanged,
      isNull,
    );
    await tap(tester, find.byTooltip('关闭'));
    await open(tester, TeachingEvaluationPlan([]));
    expect(find.text('暂无待评问卷'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
  });

  testWidgets('长清单切到预览从顶部开始，返回修改保留勾选位置', (tester) async {
    final plan = TeachingEvaluationPlan([
      for (var i = 1; i <= 24; i++)
        TeachingSurvey(id: 'q$i', teacher: '授课教师', course: '课程 $i'),
    ], remainingExcellent: 1);
    await open(tester, plan);
    final course = find.text('课程 20');
    await tester.scrollUntilVisible(
      course,
      150,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tap(tester, course);
    final y = tester.getTopLeft(course).dy;
    await tap(tester, find.text('核对清单'));
    expect(find.text(reviewTitle).hitTestable(), findsOneWidget);
    await tap(tester, find.text('返回修改'));
    expect(tester.getTopLeft(course).dy, closeTo(y, 1));
    expect(plan.scoreFor('q20'), 100);
  });

  testWidgets('窄屏深色大字：能连续拖高面板，长名称在预览中完整显示', (tester) async {
    const long = TeachingSurvey(
      id: 'long',
      teacher: '联合授课教师与课程主讲教师',
      course: '教学质量管理与课程设计专题研讨及实践（跨院系联合培养方向）',
    );
    final plan = TeachingEvaluationPlan([
      long,
      ...surveys,
    ], remainingExcellent: 1);
    await open(tester, plan, size: const Size(320, 568), scale: 2, dark: true);
    final header = find.text('优秀 0 / 1');
    final oldTop = tester.getTopLeft(header).dy;
    await tester.drag(header, const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(header).dy, lessThan(oldTop));
    await tap(tester, find.text(long.teacher));
    await tester.ensureVisible(find.text('99 分'));
    await tester.pumpAndSettle();
    await tap(tester, find.text('99 分'));
    expect(plan.scoreFor(long.id), 99);
    await tap(tester, find.text('核对清单'));
    await tester.ensureVisible(find.text(long.course));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(long.course)).maxLines, isNull);
    expect(tester.takeException(), isNull);
  });
}
