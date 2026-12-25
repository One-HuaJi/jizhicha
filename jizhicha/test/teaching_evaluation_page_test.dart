import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/academic_calendar.dart';
import 'package:jizhicha/demo_mode.dart';
import 'package:jizhicha/more_page.dart';
import 'package:jizhicha/teaching_diagnostics.dart';
import 'package:jizhicha/teaching_evaluation_page.dart';
import 'package:jizhicha/teaching_evaluation_sheet.dart';
import 'package:jizhicha/teaching_login.dart';
import 'package:jizhicha/teaching_windows_portal.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const kind = 'com.one.huaji/teaching_evaluation';
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  final rows = List.generate(
    19,
    (i) => {'course': '课程 ${i % 15}', 'teacher': '教师 ${i % 18}'},
  );
  final payload = jsonEncode({'total': 19, 'excellent': 6, 'rows': rows});

  test('按教师课程组合独立拟分，按本次名额限制，默认 89 分', () {
    final plan = parseTeachingRoster(payload)!;
    expect(plan.pending, hasLength(19));
    expect(plan.pending.map((s) => s.teacher).toSet(), hasLength(18));
    expect(plan.pending.map((s) => s.course).toSet(), hasLength(15));
    for (final row in plan.pending.take(6)) {
      expect(plan.setExcellent(row.id, true), isTrue);
    }
    expect(plan.setExcellent(plan.pending.last.id, true), isFalse);
    expect(plan.entries.where((e) => e.score == 100), hasLength(6));
    expect(plan.entries.where((e) => e.score == 89), hasLength(13));
    expect(plan.scoreFor(plan.pending.last.id), 89);
    expect(plan.setExcellent(plan.pending.first.id, true, score: 99), isTrue);
    expect(plan.entries.first.fullScoreReason, isEmpty);
    expect(plan.excellentCount, 6);
  });

  test('未知名额、不完整或重复的名单不会被拿来拟分', () {
    for (final response in [
      null,
      'null',
      '{',
      '{}',
      '[]',
      '1',
      '"bad"',
      jsonEncode({'total': 19, 'rows': rows}),
      jsonEncode({'total': 19, 'excellent': 20, 'rows': rows}),
      jsonEncode({'total': 19, 'excellent': -1, 'rows': rows}),
      jsonEncode({'total': 18, 'excellent': 6, 'rows': rows}),
      jsonEncode({
        'total': 1,
        'excellent': 1,
        'rows': [
          {'teacher': '\u200B', 'course': '课程'},
        ],
      }),
      jsonEncode({
        'total': 2,
        'excellent': 1,
        'rows': [
          {'teacher': '教师甲', 'course': '课程'},
          {'teacher': '教\u200B师甲', 'course': '课\t程'},
        ],
      }),
      jsonEncode({
        'total': 2,
        'excellent': 1,
        'rows': [rows.first, rows.first],
      }),
      jsonEncode({
        'total': 1,
        'excellent': 1,
        'rows': [
          {'teacher': '  ', 'course': '课程'},
        ],
      }),
    ]) {
      expect(parseTeachingRoster(response), isNull);
    }
  });

  const student = 'student-alpha';
  String detail(String reason, String code) =>
      teachingDiagnosticsEnabled ? '$reason ($code)' : reason;
  const maxima = [10, 5, 5, 10, 10, 5, 5, 10, 10, 5, 5, 10, 5, 5];
  String rubricFor(int index) => jsonEncode({...rows[index], 'maxima': maxima});

  final calls = <MethodCall>[];
  final activity = <bool>[];
  final channels = <MethodChannel>[];
  final creations = <Map<Object?, Object?>>[];
  Iterable<String> methods() => calls.map((call) => call.method);
  Iterable<MethodCall> actions(String name) =>
      calls.where((call) => call.method == name);
  var disposed = 0;
  var allowOpen = true;
  var fillStatus = 'filled';
  var schoolStatus = 'ready';
  var verificationStatus = 'blocked';
  var loginStatus = 'submitted';
  var handleBack = false;
  late Future<String> Function() findSurvey;
  late Future<String?> Function() read;
  late Future<String?> Function() rubric;
  late Future<Map<String, Object>> Function() applyGrades;
  late Future<Map<String, Object>> Function() confirmGrades;
  late Future<Map<String, Object>> Function() applyRubric;
  late Future<Map<String, Object>> Function() submitRubric;
  late Future<Map<String, Object>> Function() advanceRubric;

  Future<void> emit(String method, [Object? value]) async {
    final channel = channels.last;
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method, value)),
      (_) {},
    );
  }

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    calls.clear();
    activity.clear();
    channels.clear();
    creations.clear();
    disposed = 0;
    allowOpen = true;
    fillStatus = 'filled';
    schoolStatus = 'ready';
    verificationStatus = 'blocked';
    loginStatus = 'submitted';
    handleBack = false;
    findSurvey = () async => 'manual';
    read = () async => payload;
    rubric = () async => rubricFor(0);
    applyGrades = () async => {'status': 'done', 'count': 19};
    confirmGrades = () async => {'status': 'submitted'};
    applyRubric = () async => {'status': 'done', 'count': maxima.length};
    submitRubric = () async => {'status': 'submitted_current'};
    advanceRubric = () async => {'status': 'all_done'};
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') {
        final params = call.arguments as Map;
        expect(params['viewType'], kind);
        final bytes = params['params'] as Uint8List;
        final decoded = const StandardMessageCodec().decodeMessage(
          ByteData.sublistView(bytes),
        );
        creations.add(decoded! as Map<Object?, Object?>);
        final channel = MethodChannel('$kind/${params['id']}');
        channels.add(channel);
        messenger.setMockMethodCallHandler(channel, (method) async {
          if (method.method == 'setActive') {
            activity.add(method.arguments as bool);
            return null;
          }
          if (method.method == 'destroyWeb') {
            return true;
          }
          calls.add(method);
          switch (method.method) {
            case 'open':
              return allowOpen;
            case 'pageInfo':
              return {
                'route': '/my-task/answer-Final-evaluate',
                'title': '模拟提示',
                'buttons': '确定、取消',
              };
            case 'findSurvey':
              return findSurvey();
            case 'cancelWork':
              return true;
            case 'prepareSchool':
              return schoolStatus;
            case 'fillLogin':
              return fillStatus;
            case 'completeSlider':
              return {'status': verificationStatus, 'attempts': 1};
            case 'submitLogin':
              return {'status': loginStatus};
            case 'roster':
              return read();
            case 'applyGrades':
              return applyGrades();
            case 'confirmGrades':
              return confirmGrades();
            case 'rubric':
              return rubric();
            case 'applyRubric':
              return applyRubric();
            case 'submitRubric':
              return submitRubric();
            case 'advanceRubric':
              return advanceRubric();
            case 'back':
              return handleBack;
            default:
              fail('Unexpected portal action: ${method.method}');
          }
        });
      }
      if (call.method == 'dispose') disposed++;
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    for (final channel in channels) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    // 即使调用方捕获了平台异常，也不能把未约定的调用当作测试成功。
    expect(
      methods(),
      everyElement(
        isIn(const [
          'open',
          'pageInfo',
          'back',
          'findSurvey',
          'cancelWork',
          'prepareSchool',
          'fillLogin',
          'completeSlider',
          'submitLogin',
          'roster',
          'applyGrades',
          'confirmGrades',
          'rubric',
          'applyRubric',
          'submitRubric',
          'advanceRubric',
        ]),
      ),
    );
  });

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  // 不用 pumpAndSettle 等状态机：待处理的网页进度动画可以一直在跑。
  Future<void> tick(WidgetTester tester, [int ms = 100]) async {
    await tester.pump();
    await tester.pump(Duration(milliseconds: ms));
    await tester.pump();
    expect(tester.takeException(), isNull);
  }

  Future<void> stage(WidgetTester tester, String value) async {
    await emit('stage', value);
    await tick(tester);
  }

  Finder dialogText(String text) => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.textContaining(text),
  );

  // 助手遮盖页面时同一 WebView 仍须挂载，但不能接收触摸或被读屏读到。
  void checkPortal(WidgetTester tester, {bool visible = false}) {
    final web = tester.element(find.byType(PlatformViewLink));
    expect(
      web.findAncestorWidgetOfExactType<IgnorePointer>()?.ignoring,
      !visible,
    );
    expect(
      web.findAncestorWidgetOfExactType<ExcludeSemantics>()?.excluding,
      !visible,
    );
  }

  Future<void> approveGrades(WidgetTester tester) async {
    await tick(tester, 350);
    expect(find.text('确认等级并提交'), findsOneWidget);
    checkPortal(tester);
    await tester.tap(find.text('确认并提交'));
    await tick(tester, 350);
  }

  void checkWaitingForRubric(WidgetTester tester) {
    checkPortal(tester);
    expect(find.text('正在等待课程评分'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(actions('rubric'), isEmpty);
  }

  Future<void> enter(
    WidgetTester tester, {
    String studentId = student,
    bool ready = true,
    bool assisted = true,
  }) async {
    final before = channels.length;
    await tap(tester, find.text('教学评价'));
    expect(channels, hasLength(before));
    expect(find.text('自主填写'), findsOneWidget);
    expect(find.text('我帮你填'), findsOneWidget);
    await tester.tap(find.text(assisted ? '我帮你填' : '自主填写'));
    await tick(tester, 450);
    await tick(tester, 450);
    expect(channels, hasLength(before + 1));
    expect(creations.last, {
      'studentId': studentId.trim(),
      'assisted': assisted,
    });
    final entry = Uri.parse(actions('open').last.arguments as String);
    expect(entry.origin, 'https://jpv2-2.mycospxk.com');
    expect(entry.path, '/wx/ver4.5.0/index.html');
    expect(entry.query, 'v=4.9.0');
    expect(entry.fragment.split('/'), ['', 'home', 'homepage', 'main']);
    if (allowOpen && ready) await emit('ready');
    if (ready) await tick(tester);
  }

  Future<void> open(
    WidgetTester tester, {
    String studentId = student,
    bool ready = true,
    bool assisted = true,
  }) async {
    await tester.pumpWidget(MaterialApp(home: MorePage(studentId: studentId)));
    expect(channels, isEmpty);
    expect(find.text('本地演练'), findsNothing);
    await enter(tester, studentId: studentId, ready: ready, assisted: assisted);
    expect(methods(), ['open']);
  }

  Future<void> startRubric(WidgetTester tester) async {
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    await stage(tester, 'rubric');
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  Future<void> menu(WidgetTester tester, String label) async {
    await tap(tester, find.byTooltip('更多操作'));
    await tap(tester, find.text(label));
  }

  Future<String> logText(WidgetTester tester) async {
    await menu(tester, '诊断日志');
    final log = tester
        .widget<SelectableText>(find.byType(SelectableText))
        .data!;
    await tap(tester, find.byTooltip('关闭'));
    return log;
  }

  void checkRubric(int index, int score) {
    final args = actions('applyRubric').last.arguments as Map;
    final scores = (args['scores'] as List).cast<int>();
    expect(scores, hasLength(maxima.length));
    expect(scores.reduce((a, b) => a + b), score);
    for (var i = 0; i < maxima.length; i++) {
      expect(scores[i], inInclusiveRange(0, maxima[i]));
    }
    expect(args, {
      ...rows[index],
      'score': score,
      'scores': scores,
      'maxima': maxima,
      'comment': isA<String>().having(
        (v) => v.trim().length,
        'length',
        inInclusiveRange(30, 300),
      ),
      'fullScoreReason': score == 100
          ? isA<String>().having(
              (v) => v.trim().length,
              'length',
              inInclusiveRange(30, 300),
            )
          : '',
    });
  }

  testWidgets('小屏大字：修改、取消、提交保持水平；修改后同一方案确认且不写锁定行', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 780);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.7;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    read = () => Future.value(
      jsonEncode({
        'total': 3,
        'excellent': 1,
        'state': 'partial_locked',
        'rows': [
          {...rows[0], 'grade': '良好', 'locked': true},
          rows[1],
          rows[2],
        ],
      }),
    );
    await open(tester);
    await stage(tester, 'grades');
    await tick(tester, 350);
    final y = [
      '修改',
      '取消',
      '确认并提交',
    ].map((s) => tester.getCenter(find.text(s)).dy).toList();
    expect(y[0], closeTo(y[1], 2));
    expect(y[1], closeTo(y[2], 2));
    await tap(tester, find.text('修改'));
    expect(find.byType(TeachingSelectionPanel), findsOneWidget);
    final panel = tester.widget<TeachingSelectionPanel>(
      find.byType(TeachingSelectionPanel),
    );
    expect(panel.fixedGrades, hasLength(1));
    expect(panel.plan.excellentCount, 1);
    expect(panel.plan.entries.map((e) => e.score), [89, 100, 89]);
    await tap(tester, find.text('99 分').first);
    expect(panel.plan.entries.map((e) => e.score), [89, 99, 89]);
    await tap(tester, find.text('一键填写'));
    expect(dialogText('99 分'), findsOneWidget);
    await tap(tester, find.text('取消'));
    expect(actions('applyGrades'), isEmpty);
    expect(actions('confirmGrades'), isEmpty);
  }, variant: android);

  testWidgets('同页完成→去答题→延迟列表→待评课程→返回列表，只有明确清零才报完成', (tester) async {
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    final grades = actions('applyGrades').single.arguments as Map;
    read = () async => actions('roster').last.arguments == null
        ? jsonEncode({
            ...grades,
            'total': rows.length,
            'state': 'locked',
            'locked': true,
            'completed': true,
          })
        : '{"waiting":"entering_rubric"}';
    await tick(tester, 700);
    expect(actions('roster').where((m) => m.arguments != null), hasLength(1));
    await tick(tester, 600);
    expect(actions('roster').where((m) => m.arguments != null), hasLength(1));
    var course = -1;
    var step = 0;
    rubric = () async => course < 0 ? '{"listing":true}' : rubricFor(course);
    advanceRubric = () async {
      step++;
      if (step == 4) {
        course = 0;
        return {'status': 'advanced'};
      }
      if (step == 5) {
        course = 1;
        return {'status': 'stay'};
      }
      if (step == 6) {
        course = -1;
        return {'status': 'wait', 'detail': 'list_zero'};
      }
      return {'status': step > 6 ? 'all_done' : 'wait'};
    };
    await stage(tester, 'rubric');
    for (var i = 0; i < 3; i++) {
      await tick(tester, 500);
    }
    expect(actions('applyRubric'), isEmpty);
    await tick(tester, 400);
    checkRubric(0, 100);
    await tick(tester, 400);
    checkRubric(1, 100);
    expect(find.text('全部课程评价已完成'), findsNothing);
    await tick(tester, 500);
    expect(find.text('全部课程评价已完成'), findsOneWidget);
    expect(actions('submitRubric'), hasLength(2));
    expect(actions('confirmGrades'), hasLength(1));
  }, variant: android);

  testWidgets('长倒计时、同页锁定无行时直接去答题，首次写入前核对实际区间，不猜未知等级', (tester) async {
    var advances = 0;
    read = () async {
      if (actions('roster').last.arguments != null) {
        return ++advances == 1
            ? '{"waiting":"notice"}'
            : '{"waiting":"entering_rubric"}';
      }
      return switch (actions('roster').length) {
        1 => '{"waiting":"hidden"}',
        <= 37 => '{"waiting":"notice"}',
        _ => '{"completed":true,"total":19,"state":"locked","locked":true}',
      };
    };
    await open(tester);
    await stage(tester, 'grades');
    await emit('stage', 'grades');
    for (var i = 0; i < 38; i++) {
      await tick(tester, 400);
    }
    expect(advances, 2);
    expect(
      actions(
        'roster',
      ).where((m) => m.arguments != null).map((m) => m.arguments),
      everyElement({'advance': true}),
    );
    checkWaitingForRubric(tester);
    expect(actions('applyGrades'), isEmpty);
    expect(actions('confirmGrades'), isEmpty);
    rubric = () async =>
        jsonEncode({...rows[0], 'maxima': maxima, 'excellent': false});
    submitRubric = () async => {'status': 'next'};
    await stage(tester, 'rubric');
    expect(actions('applyRubric'), isEmpty);
    expect(actions('submitRubric'), isEmpty);
    checkPortal(tester);
    await tester.tap(find.text('自动填写并提交'));
    await tick(tester);
    checkRubric(0, 89);
    rubric = () async =>
        jsonEncode({...rows[1], 'maxima': maxima, 'excellent': true});
    await tick(tester, 400);
    checkRubric(1, 100);
    rubric = () async => rubricFor(2);
    await tick(tester, 400);
    expect(find.text('当前课程没有匹配的等级方案'), findsOneWidget);
    expect(actions('submitRubric'), hasLength(2));
  }, variant: android);

  final completedRoster = jsonEncode({
    'total': 19,
    'excellent': 6,
    'state': 'locked',
    'completed': true,
    'locked': true,
    'rows': [
      for (var i = 0; i < rows.length; i++)
        {...rows[i], 'grade': i < 6 ? '优秀' : '良好', 'locked': true},
    ],
  });

  for (final inFlight in [false, true]) {
    testWidgets('查找待评课程时跳转等级页：${inFlight ? '等待桥接返回' : '轮询间隔'}不丢失提示和去答题', (
      tester,
    ) async {
      final pending = Completer<Map<String, Object>>();
      final beforeGrades = inFlight ? 1 : 35;
      rubric = () async => '{"listing":true}';
      advanceRubric = () async {
        final attempt = actions('advanceRubric').length;
        if (inFlight && attempt == 1) return pending.future;
        // 真正的列表还需要一轮稳定性检查，不能继承中间页已耗尽的等待次数。
        if (attempt <= beforeGrades + 1) return {'status': 'wait'};
        rubric = () async => rubricFor(0);
        return {'status': 'advanced'};
      };
      read = () async {
        if (actions('roster').length <= 13) return '{"waiting":"notice"}';
        return actions('roster').last.arguments == null
            ? completedRoster
            : '{"waiting":"entering_rubric"}';
      };
      await open(tester);
      await stage(tester, 'rubric');
      for (var i = 1; i < beforeGrades; i++) {
        await tick(tester, 450);
      }
      expect(find.text('正在查找待评课程'), findsOneWidget);
      expect(actions('advanceRubric'), hasLength(beforeGrades));
      expect(actions('roster'), isEmpty);
      checkPortal(tester);
      await stage(tester, 'grades');
      if (inFlight) pending.complete({'status': 'all_done'});
      await tick(tester, 500);
      expect(actions('roster'), isNotEmpty);
      expect(find.text('正在查找待评课程'), findsNothing);
      expect(find.text('全部课程评价已完成'), findsNothing);
      await emit('stage', 'grades');
      for (var i = 0; i < 13; i++) {
        await tick(tester, 400);
      }
      await tick(tester, 700);
      expect(actions('advanceRubric'), hasLength(beforeGrades));
      expect(
        actions('roster').where((m) => m.arguments != null).single.arguments,
        {'advance': true},
      );
      expect(actions('applyGrades'), isEmpty);
      expect(actions('confirmGrades'), isEmpty);
      checkPortal(tester);
      await stage(tester, 'rubric');
      await tick(tester, 450);
      await tick(tester, 400);
      expect(actions('advanceRubric'), hasLength(beforeGrades + 2));
      expect(find.text('确认评分并提交'), findsOneWidget);
      expect(actions('applyRubric'), isEmpty);
      expect(actions('submitRubric'), isEmpty);
      checkPortal(tester);
    }, variant: android);
  }

  testWidgets('完成页 19 行：自动等待提示、去答题和打开课程，首门匹配后仅确认一次', (tester) async {
    read = () async {
      if (actions('roster').length <= 14) return '{"waiting":"notice"}';
      return actions('roster').last.arguments == null
          ? completedRoster
          : '{"waiting":"entering_rubric"}';
    };
    await open(tester);
    await stage(tester, 'grades');
    for (var i = 0; i < 14; i++) {
      await tick(tester, 400);
    }
    await tick(tester, 700);
    expect(actions('roster').last.arguments, {'advance': true});
    expect(find.byType(AlertDialog), findsNothing);
    expect(actions('applyGrades'), isEmpty);
    expect(actions('confirmGrades'), isEmpty);
    checkWaitingForRubric(tester);
    rubric = () async => '{"listing":true}';
    advanceRubric = () async {
      if (actions('advanceRubric').length == 1) return {'status': 'wait'};
      rubric = () async => rubricFor(0);
      return {'status': 'advanced'};
    };
    await stage(tester, 'rubric');
    await tick(tester, 450);
    await tick(tester, 350);
    await stage(tester, 'rubric');
    expect(find.text('确认评分并提交'), findsOneWidget);
    expect(dialogText('优秀（6 门）'), findsOneWidget);
    expect(dialogText('其余 13 门良好'), findsOneWidget);
    expect(actions('applyRubric'), isEmpty);
    checkPortal(tester);
    await tap(tester, find.text('修改'));
    await tap(tester, find.text('99 分').first);
    await tap(tester, find.text('一键填写'));
    expect(dialogText('99 分'), findsOneWidget);
    submitRubric = () async {
      if (actions('submitRubric').length == 1) {
        rubric = () async => rubricFor(6);
        return {'status': 'next'};
      }
      return {'status': 'submitted_current'};
    };
    advanceRubric = () async => {'status': 'all_done'};
    await tester.tap(find.text('确认并提交'));
    await tick(tester, 250);
    checkRubric(0, 99);
    await tick(tester, 400);
    checkRubric(6, 89);
    expect(actions('submitRubric'), hasLength(2));
    expect(find.text('全部课程评价已完成'), findsOneWidget);
    expect(actions('applyGrades'), isEmpty);
    expect(actions('confirmGrades'), isEmpty);
    checkPortal(tester);
  }, variant: android);

  testWidgets('已确认方案后等待迟到的提示、列表和回退入口，全程不重复点击或露出平台', (tester) async {
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    var reads = 0;
    read = () async {
      if (actions('roster').last.arguments != null) {
        return '{"waiting":"entering_rubric"}';
      }
      return switch (++reads) {
        1 => '{"completed":true,"total":19,"state":"locked","locked":true}',
        2 => '{"waiting":"notice"}',
        _ => '{"listing":true}',
      };
    };
    await tick(tester, 700);
    await tick(tester, 400);
    await tick(tester, 400);
    checkWaitingForRubric(tester);
    expect(reads, greaterThanOrEqualTo(3));
    expect(actions('roster').where((m) => m.arguments != null), hasLength(1));
    var card = -1;
    rubric = () async {
      if (actions('rubric').length == 1) return '{"waiting":"hidden"}';
      return card < 0 ? '{"listing":true}' : rubricFor(card);
    };
    advanceRubric = () async {
      if (actions('advanceRubric').length < 34) return {'status': 'wait'};
      if (card < 0) {
        card = 0;
        return {'status': 'advanced'};
      }
      if (card == 0) {
        if (actions('advanceRubric').length == 35) {
          return {'status': 'course_done'};
        }
        card = 1;
        return {'status': 'advanced'};
      }
      return {'status': 'all_done'};
    };
    await stage(tester, 'rubric');
    await tick(tester, 350);
    for (var i = 0; i < 33; i++) {
      await tick(tester, 450);
    }
    expect(find.text('全部课程评价已完成'), findsNothing);
    expect(actions('applyRubric'), isEmpty);
    checkPortal(tester);
    await tick(tester, 350);
    checkRubric(0, 100);
    expect(find.text('全部课程评价已完成'), findsNothing);
    await tick(tester, 450);
    await tick(tester, 350);
    checkRubric(1, 100);
    expect(actions('submitRubric'), hasLength(2));
    expect(actions('confirmGrades'), hasLength(1));
    expect(find.text('全部课程评价已完成'), findsOneWidget);
    checkPortal(tester);
  }, variant: android);

  testWidgets('等级和评分验证阻断时仅原生提示，不继续操作或自行交出网页', (tester) async {
    read = rubric = () async => '{"error":"challenge"}';
    await open(tester);
    for (final name in ['grades', 'rubric']) {
      await stage(tester, name);
      await tick(tester, 1000);
      expect(find.text('请先在平台完成验证'), findsOneWidget);
      checkPortal(tester);
    }
    expect(methods(), ['open', 'roster', 'rubric']);
  }, variant: android);

  testWidgets('同数量名单被调换或平台区间冲突时停止，不进入错误课程', (tester) async {
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    final grades = actions('applyGrades').single.arguments as Map;
    final locked = (grades['rows'] as List)
        .map((r) => {...(r as Map)})
        .toList();
    locked[0]['teacher'] = '另一位教师';
    read = () async => jsonEncode({
      ...grades,
      'rows': locked,
      'total': rows.length,
      'state': 'locked',
      'locked': true,
      'completed': true,
    });
    await tick(tester, 800);
    expect(find.textContaining('已锁定的课程或等级有变化'), findsOneWidget);
    expect(actions('roster').where((m) => m.arguments != null), isEmpty);
    rubric = () async =>
        jsonEncode({...rows.first, 'maxima': maxima, 'excellent': false});
    await stage(tester, 'rubric');
    expect(find.textContaining('等级与已存方案不一致'), findsOneWidget);
    expect(actions('applyRubric'), isEmpty);
  }, variant: android);

  testWidgets('空列表有界等待，不报全部完成；同一条事件不造成多条轮询', (tester) async {
    rubric = () async => '{"listing":true}';
    advanceRubric = () async => {'status': 'wait', 'detail': 'list_loading'};
    await open(tester);
    await stage(tester, 'rubric');
    await stage(tester, 'rubric');
    for (var i = 0; i < 37; i++) {
      await tick(tester, 460);
    }
    expect(actions('advanceRubric'), hasLength(36));
    expect(find.textContaining('课程列表加载超时'), findsOneWidget);
    checkPortal(tester, visible: true);
    expect(find.textContaining('弹窗：模拟提示 · 按钮：确定、取消'), findsOneWidget);
    expect(find.text('全部课程评价已完成'), findsNothing);
    expect(actions('applyRubric'), isEmpty);
    expect(actions('submitRubric'), isEmpty);
  }, variant: android);

  testWidgets('答卷提示消失后继续，分数达平台阈值时良好也仅补一次原因', (tester) async {
    rubric = () async => actions('rubric').length == 1
        ? '{"waiting":"notice"}'
        : jsonEncode({
            ...rows[6],
            'maxima': maxima,
            'excellent': false,
            'minComment': 30,
          });
    submitRubric = () async => {
      'status': actions('submitRubric').length == 1
          ? 'reason_pending'
          : 'submitted_current',
    };
    await startRubric(tester);
    expect(actions('applyRubric'), isEmpty);
    await tick(tester, 400);
    checkRubric(6, 89);
    expect(actions('submitRubric'), hasLength(2));
    expect(
      actions('applyRubric').first.arguments,
      actions('applyRubric').last.arguments,
    );
    expect(find.text('全部课程评价已完成'), findsOneWidget);
  }, variant: android);

  testWidgets('陌生答卷弹窗停止轮询，露出原页面和脱敏诊断，不填写', (tester) async {
    rubric = () async => '{"error":"dialog"}';
    await open(tester);
    await stage(tester, 'rubric');
    for (var i = 0; i < 4; i++) {
      await tick(tester, 350);
    }
    checkPortal(tester, visible: true);
    expect(
      find.textContaining('/my-task/answer-Final-evaluate'),
      findsOneWidget,
    );
    expect(find.textContaining('模拟提示'), findsOneWidget);
    expect(actions('rubric'), hasLength(5));
    expect(actions('applyRubric'), isEmpty);
    expect(actions('submitRubric'), isEmpty);
  }, variant: android);

  for (final target in [89, 100]) {
    testWidgets('真机 11 题含两道 15 分，遮罩先挂载再显示答卷提示，核对后得到 $target 分', (tester) async {
      const limits = [10, 5, 10, 5, 5, 10, 10, 5, 15, 15, 10];
      rubric = () async => switch (actions('rubric').length) {
        1 => '{"error":"dialog"}',
        2 => '{"waiting":"notice"}',
        3 => '{"error":"dialog"}',
        _ => jsonEncode({
          ...rows[target == 100 ? 0 : 6],
          'maxima': limits,
          'excellent': target == 100,
          'minComment': 30,
        }),
      };
      applyRubric = () async => {'status': 'done', 'count': limits.length};
      await startRubric(tester);
      for (var i = 0; i < 3; i++) {
        expect(actions('applyRubric'), isEmpty);
        await tick(tester, 350);
      }
      final plan = actions('applyRubric').single.arguments as Map;
      final scores = (plan['scores'] as List).cast<int>();
      expect(scores.reduce((a, b) => a + b), target);
      expect(scores.length, limits.length);
      for (var i = 0; i < limits.length; i++) {
        expect(scores[i], inInclusiveRange(0, limits[i]));
      }
      expect(actions('submitRubric'), hasLength(1));
      expect(find.text('全部课程评价已完成'), findsOneWidget);
      checkPortal(tester);
    }, variant: android);
  }

  testWidgets('提交未知、重复通知和重试都不重放，日志只记录弹窗区域', (tester) async {
    submitRubric = () async => {'status': 'blocked', 'detail': 'dialog'};
    await startRubric(tester);
    await emit('dialogRegion', 5);
    await emit('dialogRegion', 10);
    await emit('dialogRegion', '不能进日志');
    await stage(tester, 'rubric');
    expect(find.text('重试'), findsNothing);
    expect(actions('submitRubric'), hasLength(1));
    if (teachingDiagnosticsEnabled) {
      final log = await logText(tester);
      expect(log, contains('[dialog_rubric] 数量 5'));
      expect(log, isNot(contains('不能进日志')));
      expect(log, isNot(contains('[dialog_rubric] 数量 10')));
    }
    checkPortal(tester, visible: true);
    expect(
      find.textContaining('/my-task/answer-Final-evaluate'),
      findsOneWidget,
    );
    await tap(tester, find.text('填写评分'));
    expect(actions('submitRubric'), hasLength(1));
    expect(find.textContaining('未重复提交'), findsOneWidget);
  }, variant: android);

  testWidgets('暂停 A 后意外回到列表，恢复不得打开 B', (tester) async {
    final pending = Completer<Map<String, Object>>();
    applyRubric = () => pending.future;
    await startRubric(tester);
    await tap(tester, find.text('暂停填写'));
    pending.complete({'status': 'interrupted', 'count': 0});
    rubric = () async => '{"listing":true}';
    await tap(tester, find.text('继续填写'));
    expect(find.textContaining('课程已切换'), findsOneWidget);
    expect(actions('advanceRubric'), isEmpty);
    expect(actions('submitRubric'), isEmpty);
  }, variant: android);

  testWidgets('暂停后接管平台不会自动点击新页，点读取名单才处理倒计时并进入答题', (tester) async {
    final pending = Completer<Map<String, Object>>();
    applyRubric = () => pending.future;
    await startRubric(tester);
    await tap(tester, find.text('暂停填写'));
    pending.complete({'status': 'interrupted', 'count': 0});
    await tap(tester, find.text('查看平台页面'));
    var reads = 0;
    read = () async {
      if (actions('roster').last.arguments != null) {
        return '{"waiting":"entering_rubric"}';
      }
      if (++reads == 1) return '{"waiting":"notice"}';
      return '{"completed":true,"total":19,"state":"locked","locked":true}';
    };
    await stage(tester, 'grades');
    await tick(tester, 1000);
    expect(reads, 0);
    expect(find.text('请核对平台已填内容'), findsOneWidget);
    checkPortal(tester, visible: true);
    await tester.tap(find.text('读取名单'));
    await tick(tester);
    await tick(tester, 400);
    checkPortal(tester);
    expect(actions('roster').last.arguments, {'advance': true});
    await stage(tester, 'rubric');
    expect(find.text('自动填写并提交'), findsOneWidget);
    expect(actions('applyRubric'), hasLength(1));
    expect(actions('submitRubric'), isEmpty);
  }, variant: android);

  testWidgets('列表加载时暂停再继续仍等待待评课程，不需要返回网页', (tester) async {
    rubric = () async => '{"listing":true}';
    advanceRubric = () async => {'status': 'wait'};
    await startRubric(tester);
    await tap(tester, find.text('暂停填写'));
    await tick(tester, 1000);
    expect(actions('advanceRubric'), hasLength(1));
    advanceRubric = () async => {'status': 'advanced'};
    await tester.tap(find.text('继续填写'));
    await tick(tester);
    rubric = () async => rubricFor(0);
    advanceRubric = () async => {'status': 'all_done'};
    await tick(tester, 400);
    expect(actions('submitRubric'), hasLength(1));
    expect(find.text('全部课程评价已完成'), findsOneWidget);
    checkPortal(tester);
  }, variant: android);

  testWidgets('从已登录首页直达问卷只探测一次，登录信息失配时有明确的手动入口', (tester) async {
    await open(tester, ready: false);
    await stage(tester, 'home');
    await emit('ready');
    await tick(tester, 600);
    await stage(tester, 'home');
    expect(await hasTeachingSessionHint(student), isTrue);
    expect(actions('findSurvey'), hasLength(1));
    await stage(tester, 'login');
    fillStatus = 'school';
    await tester.enterText(find.byType(TextField).last, 'demo-only');
    await tap(tester, find.text('继续验证'));
    expect(find.text('请先选择湖南科技学院'), findsOneWidget);
    await tap(tester, find.text('查看平台页面'));
    checkPortal(tester, visible: true);
    expect(actions('prepareSchool'), hasLength(1));
    expect(actions('fillLogin'), hasLength(1));
  }, variant: android);

  for (final reason in ['login', 'failed']) {
    testWidgets('等级确认途中 $reason，不接受迟到成功，也不二次提交', (tester) async {
      final pending = Completer<Map<String, Object>>();
      confirmGrades = () => pending.future;
      await open(tester);
      await stage(tester, 'grades');
      await approveGrades(tester);
      if (reason == 'login') {
        await stage(tester, 'login');
      } else {
        await emit('failed');
        await tick(tester);
        await tester.tap(find.text('重新打开'));
        await tick(tester, 450);
        await emit('ready');
        await tick(tester);
      }
      pending.complete({'status': 'submitted'});
      await stage(tester, 'grades');
      await tick(tester, 500);
      expect(actions('applyGrades'), hasLength(1));
      expect(actions('confirmGrades'), hasLength(1));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('核对上次等级提交结果'), findsOneWidget);
      await stage(tester, 'rubric');
      expect(actions('applyRubric'), isEmpty);
    }, variant: android);
  }

  testWidgets('答卷回到列表不是回执，旧卡片重现不能重复给分', (tester) async {
    submitRubric = () async => {'status': 'returned'};
    await startRubric(tester);
    await tick(tester, 400);
    expect(find.textContaining('已完成 1 门课程'), findsNothing);
    expect(actions('applyRubric'), hasLength(1));
    rubric = () async => '{"listing":true}';
    advanceRubric = () async => {'status': 'all_done'};
    await tick(tester, 400);
    expect(find.text('全部课程评价已完成'), findsOneWidget);
    expect(find.text('已完成 1 门课程'), findsOneWidget);
    expect(actions('submitRubric'), hasLength(1));
  }, variant: android);

  testWidgets('评分提交途中重新登录，同一门课不自动重发', (tester) async {
    final pending = Completer<Map<String, Object>>();
    submitRubric = () => pending.future;
    await startRubric(tester);
    await stage(tester, 'login');
    pending.complete({'status': 'submitted_current'});
    await tester.enterText(find.byType(TextField).last, 'demo-only');
    await tap(tester, find.text('继续验证'));
    await stage(tester, 'rubric');
    expect(actions('submitRubric'), hasLength(1));
    expect(find.textContaining('未重复提交'), findsOneWidget);
    expect(find.text('全部课程评价已完成'), findsNothing);
  }, variant: android);

  testWidgets('暂停后原锁定等级消失，同样的课程和名额也不能静默重写', (tester) async {
    read = () async => jsonEncode({
      'total': 19,
      'excellent': 6,
      'state': 'partial_locked',
      'rows': [
        {...rows.first, 'grade': '优秀', 'locked': true},
        ...rows.skip(1),
      ],
    });
    final pending = Completer<Map<String, Object>>();
    applyGrades = () => pending.future;
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    await tap(tester, find.text('暂停填写'));
    pending.complete({'status': 'interrupted', 'count': 1});
    read = () async => payload;
    await tap(tester, find.text('继续填写'));
    expect(find.text('名单或已选项发生变化，请重新核对'), findsOneWidget);
    expect(actions('applyGrades'), hasLength(1));
    expect(actions('confirmGrades'), isEmpty);
  }, variant: android);

  testWidgets('取消模式选择不建页面、不开网页、不读账号', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: MorePage(studentId: student)),
    );
    await tap(tester, find.text('教学评价'));
    expect(find.text('自主填写'), findsOneWidget);
    expect(find.text('我帮你填'), findsOneWidget);
    expect(find.byType(PlatformViewLink, skipOffstage: false), findsNothing);
    await back(tester);
    expect(creations, isEmpty);
    expect(calls, isEmpty);
    expect(find.byType(MorePage), findsOneWidget);
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
  }, variant: android);

  testWidgets('自主填写完全由本人操作，任意网页阶段不引入辅助调用或按钮', (tester) async {
    await open(tester, studentId: ' $student ', assisted: false);
    for (final name in ['home', 'login', 'grades', 'rubric', 'home']) {
      await stage(tester, name);
      await tick(tester, 1100);
      expect(find.byType(TeachingSelectionPanel), findsNothing);
      expect(find.byType(TeachingLoginPanel), findsNothing);
      checkPortal(tester, visible: true);
      for (final text in ['填入账号', '一键填写', '填写评分', '暂停填写', '继续验证']) {
        expect(find.text(text), findsNothing);
      }
    }
    expect(methods(), ['open']);
    handleBack = true;
    await back(tester);
    expect(disposed, 0);
    handleBack = false;
    await back(tester);
    expect(disposed, 1);
    expect(methods(), ['open', 'back', 'back']);
    expect(find.byType(TeachingEvaluationPage), findsNothing);
    await enter(tester);
    await stage(tester, 'login');
    expect(creations.map((p) => p['assisted']), [false, true]);
    expect(actions('prepareSchool'), hasLength(1));
  }, variant: android);

  testWidgets('辅助首页等待就绪后才查入口，manual 不写入，opened 不等于拿到名单', (tester) async {
    await open(tester);
    checkPortal(tester);
    expect(actions('findSurvey'), isEmpty);
    await tick(tester, 500);
    expect(actions('findSurvey').single.arguments, isNull);
    await tick(tester, 1600);
    expect(methods(), ['open', 'findSurvey']);
    checkPortal(tester);
    expect(find.text('查看平台页面'), findsOneWidget);
    await back(tester);
    var attempt = 0;
    findSurvey = () async => ++attempt == 1 ? 'wait' : 'opened';
    await enter(tester);
    for (var i = 0; i < 8 && attempt < 2; i++) {
      await tick(tester, 650);
    }
    expect(attempt, 2);
    expect(actions('roster'), isEmpty);
    expect(actions('applyGrades'), isEmpty);
    await stage(tester, 'grades');
    expect(actions('roster'), hasLength(1));
    expect(find.byType(TeachingSelectionPanel), findsNothing);
    expect(actions('applyGrades'), isEmpty);
    await approveGrades(tester);
    expect(actions('applyGrades'), hasLength(1));
    expect(actions('confirmGrades'), hasLength(1));
  }, variant: android);

  testWidgets(
    'Windows：更多 → 教学评价 → 我帮你填，手动验证、弹层和退出共用同一窗口',
    (tester) async {
      const factory = MethodChannel(kind);
      const view = MethodChannel('$kind/81');
      final bounds = <List<Object?>>[];
      var destroyed = 0;
      messenger.setMockMethodCallHandler(factory, (call) async {
        expect(call.method, 'create');
        expect(call.arguments, {
          'profile': sha256.convert(utf8.encode(student)).toString(),
          'assisted': true,
        });
        channels.add(view);
        return 81;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(factory, null));
      messenger.setMockMethodCallHandler(view, (call) async {
        if (call.method == 'setBounds') {
          bounds.add(call.arguments as List<Object?>);
          return null;
        }
        if (call.method == 'destroyWeb') {
          destroyed++;
          return true;
        }
        calls.add(call);
        return switch (call.method) {
          'open' => true,
          'prepareSchool' => 'ready',
          'fillLogin' => 'filled',
          'completeSlider' => {'status': 'manual', 'attempts': 0, 'dpr': 1.0},
          'findSurvey' => 'manual',
          'back' => false,
          _ => fail('Unexpected Windows method: ${call.method}'),
        };
      });
      await tester.pumpWidget(
        const MaterialApp(home: MorePage(studentId: student)),
      );
      await tap(tester, find.text('教学评价'));
      await tester.tap(find.text('我帮你填'));
      await tick(tester, 450);
      await tick(tester, 450);
      expect(find.byType(TeachingWindowsPortal), findsOneWidget);
      expect(find.byType(PlatformViewLink), findsNothing);
      expect(methods(), ['open']);
      expect(bounds.last.last, false);
      await emit('stage', 'login');
      await emit('ready');
      await tick(tester, 400);
      expect(find.byType(TeachingLoginPanel), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'fixture-only');
      await tester.tap(find.text('继续验证'));
      await tick(tester);
      expect(find.text('登录验证'), findsOneWidget);
      expect(bounds.last.last, true);
      expect(actions('submitLogin'), isEmpty);
      await tester.tap(find.byTooltip('更多操作'));
      await tick(tester, 400);
      expect(bounds.last.last, false);
      await tester.tapAt(const Offset(10, 500));
      await tick(tester, 400);
      await tick(tester);
      expect(bounds.last.last, true);
      await stage(tester, 'home');
      await tick(tester, 650);
      expect(actions('findSurvey'), hasLength(1));
      expect(bounds.last.last, false);
      await tap(tester, find.text('查看平台页面'));
      expect(bounds.last.last, true);
      expect(channels, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      expect(destroyed, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('辅助登录内嵌，点击继续才填入，重开不自动取用密码，日志不泄露表单', (tester) async {
    const password = ' A+test!"# ';
    await open(tester);
    await stage(tester, 'login');
    expect(methods(), ['open', 'prepareSchool']);
    expect(calls.last.arguments, isNull);
    expect(find.byType(TeachingLoginPanel), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('湖南科技学院'), findsOneWidget);
    expect(actions('fillLogin'), isEmpty);
    await tester.enterText(find.byType(TextField).last, password);
    await tap(tester, find.text('保存在本机'));
    await tester.tap(find.text('继续验证'));
    await tick(tester);
    expect(actions('fillLogin').single.arguments, {
      'username': student,
      'password': password,
    });
    checkPortal(tester);
    expect(find.text('请在平台完成滑块验证并登录'), findsOneWidget);
    expect(find.text('登录验证'), findsNothing);
    await stage(tester, 'login');
    await emit('ready');
    await tick(tester, 900);
    expect(methods(), ['open', 'prepareSchool', 'fillLogin', 'completeSlider']);
    expect(find.text('正在准备登录'), findsNothing);
    await tap(tester, find.text('查看平台页面'));
    checkPortal(tester, visible: true);
    expect(find.text('登录验证'), findsOneWidget);
    await back(tester);
    await enter(tester);
    await stage(tester, 'login');
    expect(find.text(student), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(actions('fillLogin'), hasLength(1));
    await tap(tester, find.text('继续验证'));
    expect(
      actions('fillLogin').last.arguments,
      actions('fillLogin').first.arguments,
    );
    if (teachingDiagnosticsEnabled) {
      final log = await logText(tester);
      expect(log, contains('[login_filled]'));
      expect(log, isNot(contains(student)));
      expect(log, isNot(contains(password)));
    }
  }, variant: android);

  testWidgets('会话提示不等于已登录，登录后后台回前台仍只查一次问卷', (tester) async {
    await saveTeachingSessionHint(student, active: true);
    await open(tester, ready: false);
    await stage(tester, 'login');
    await emit('ready');
    await tick(tester);
    expect(find.byType(TeachingLoginPanel), findsOneWidget);
    expect(actions('findSurvey'), isEmpty);
    await tester.enterText(find.byType(TextField).last, 'sample password');
    await tap(tester, find.text('继续验证'));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tick(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tick(tester);
    checkPortal(tester);
    await stage(tester, 'home');
    await emit('ready');
    await tick(tester, 750);
    expect(actions('findSurvey'), hasLength(1));
    expect(actions('prepareSchool'), hasLength(1));
    checkPortal(tester);
    expect(await hasTeachingSessionHint(student), isTrue);
  }, variant: android);

  for (final status in ['submitted', 'blocked']) {
    testWidgets('登录 $status 保留原生层且不重新准备、提交；登录状态以路由为准', (tester) async {
      verificationStatus = 'missing';
      loginStatus = status;
      await open(tester);
      await stage(tester, 'login');
      await tester.enterText(find.byType(TextField).last, 'demo-only');
      await tester.tap(find.text('继续验证'));
      await tick(tester, 500);
      await stage(tester, 'login');
      checkPortal(tester);
      expect(await hasTeachingSessionHint(student), isFalse);
      expect(actions('prepareSchool'), hasLength(1));
      expect(actions('submitLogin').single.arguments, isNull);
      if (status == 'submitted') {
        expect(find.text('正在验证登录'), findsOneWidget);
        await stage(tester, 'grades');
        expect(actions('roster'), hasLength(1));
        expect(await hasTeachingSessionHint(student), isTrue);
      } else {
        expect(find.text('请在平台完成验证并登录'), findsOneWidget);
        expect(find.text('查看平台页面'), findsOneWidget);
      }
      checkPortal(tester);
    }, variant: android);
  }

  testWidgets('查找中的迟到 wait 不得跨登录阶段重试或让内嵌登录消失', (tester) async {
    final pending = Completer<String>();
    findSurvey = () => pending.future;
    await open(tester);
    await tick(tester, 500);
    expect(actions('findSurvey'), hasLength(1));
    await stage(tester, 'login');
    pending.complete('wait');
    await tick(tester, 2000);
    expect(methods(), ['open', 'findSurvey', 'prepareSchool']);
    expect(find.byType(TeachingLoginPanel), findsOneWidget);
    expect(actions('fillLogin'), isEmpty);
  }, variant: android);

  testWidgets('登录先于就绪时只准备一次，切页后不再传出账号', (tester) async {
    await open(tester, ready: false);
    await stage(tester, 'login');
    expect(methods(), ['open']);
    await emit('ready');
    await tick(tester);
    await emit('ready');
    await tick(tester, 1000);
    expect(methods(), ['open', 'prepareSchool']);
    await tester.enterText(find.byType(TextField).last, 'demo-only');
    await stage(tester, 'home');
    expect(find.byType(TeachingLoginPanel), findsNothing);
    expect(actions('fillLogin'), isEmpty);
  }, variant: android);

  testWidgets('选校不成功时提示手动查看平台，不代操作账号或验证', (tester) async {
    schoolStatus = 'manual';
    await open(tester);
    await stage(tester, 'login');
    expect(find.byType(TeachingLoginPanel), findsNothing);
    checkPortal(tester);
    expect(find.text('查看平台页面'), findsOneWidget);
    expect(methods(), ['open', 'prepareSchool']);
  }, variant: android);

  testWidgets('应用内确认前只读名单，确认后自动填 6 优秀 13 良好并只提交一次', (tester) async {
    await open(tester);
    await stage(tester, 'grades');
    await stage(tester, 'grades');
    expect(methods(), ['open', 'roster']);
    for (var i = 0; i < 6; i++) {
      expect(dialogText('课程 $i'), findsOneWidget);
      expect(dialogText('教师 $i'), findsOneWidget);
    }
    expect(dialogText('教师 6'), findsNothing);
    expect(dialogText('其余 13 门良好 89 分。确认后自动提交等级和各门课程的评分。'), findsOneWidget);
    await approveGrades(tester);
    expect(activity, isEmpty);
    expect(find.byType(TeachingSelectionPanel), findsNothing);
    expect(find.text('一键填写'), findsNothing);
    checkWaitingForRubric(tester);
    expect(channels, hasLength(1));
    expect(disposed, 0);
    expect(methods(), ['open', 'roster', 'applyGrades', 'confirmGrades']);
    expect(actions('confirmGrades').single.arguments, isNull);
    expect(actions('applyGrades').single.arguments, {
      'excellent': 6,
      'rows': [
        for (var index = 0; index < rows.length; index++)
          {...rows[index], 'grade': index < 6 ? '优秀' : '良好'},
      ],
    });
    await stage(tester, 'grades');
    expect(methods(), ['open', 'roster', 'applyGrades', 'confirmGrades']);
    checkWaitingForRubric(tester);
    expect(find.text('确认等级并提交'), findsNothing);
    expect(find.text('选择优秀'), findsNothing);
    if (teachingDiagnosticsEnabled) {
      await stage(tester, 'rubric');
      final log = await logText(tester);
      expect(log, contains('[grades_done]'));
      for (final value in [student, '教师 0', '课程 0']) {
        expect(log, isNot(contains(value)));
      }
    }
  }, variant: android);

  testWidgets('应用内取消后保留助手，重复通知也不填写或提交', (tester) async {
    await open(tester);
    await stage(tester, 'grades');
    await tick(tester, 350);
    expect(find.text('确认等级并提交'), findsOneWidget);
    await tap(tester, find.text('取消'));
    await stage(tester, 'grades');
    expect(find.text('确认等级并提交'), findsNothing);
    expect(find.text('重试'), findsOneWidget);
    checkPortal(tester);
    await tap(tester, find.text('查看平台页面'));
    checkPortal(tester, visible: true);
    expect(find.text('读取名单'), findsOneWidget);
    expect(methods(), ['open', 'roster']);
  }, variant: android);

  testWidgets('等待本人确认时网页已切换，关闭过期对话框且不执行', (tester) async {
    await open(tester);
    await stage(tester, 'grades');
    expect(find.text('确认等级并提交'), findsOneWidget);
    await stage(tester, 'other');
    expect(find.text('确认等级并提交'), findsNothing);
    expect(methods(), ['open', 'roster']);
  }, variant: android);

  testWidgets('等待确认时短暂失去焦点不重复读名单或弹窗，仍须本人确认', (tester) async {
    await open(tester);
    await stage(tester, 'grades');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tick(tester, 450);
    expect(methods(), ['open', 'roster']);
    expect(find.byType(AlertDialog, skipOffstage: false), findsOneWidget);
    await approveGrades(tester);
    checkPortal(tester);
    expect(methods(), ['open', 'roster', 'applyGrades', 'confirmGrades']);
  }, variant: android);

  testWidgets('网页提交暂不可用时应用内提示，不重复提交', (tester) async {
    confirmGrades = () async => {'status': 'disabled'};
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    await stage(tester, 'grades');
    expect(methods(), ['open', 'roster', 'applyGrades', 'confirmGrades']);
    expect(find.text('等级已填好，请核对后点击确认并提交'), findsOneWidget);
    checkPortal(tester);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('查看平台页面'), findsOneWidget);
  }, variant: android);

  testWidgets('提交等级期间首次出现长倒计时，等待桥接层完成并且不重复确认', (tester) async {
    final pending = Completer<Map<String, Object>>();
    confirmGrades = () => pending.future;
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    await tick(tester, 18000);
    expect(find.text('正在提交等级'), findsOneWidget);
    pending.complete({'status': 'submitted'});
    await tick(tester);
    checkWaitingForRubric(tester);
    expect(actions('confirmGrades'), hasLength(1));
    await stage(tester, 'rubric');
    expect(actions('submitRubric'), hasLength(1));
  }, variant: android);

  testWidgets('提交等级时显示完整进度，验证阻断后重试只重读已填名单', (tester) async {
    final pending = Completer<Map<String, Object>>();
    confirmGrades = () => pending.future;
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    checkPortal(tester);
    expect(find.text('正在提交等级'), findsOneWidget);
    expect(find.text('19 / 19'), findsOneWidget);
    pending.complete({
      'status': 'blocked',
      'detail': 'challenge',
      'reason': 'after_submit',
    });
    await tick(tester);
    checkPortal(tester);
    expect(find.text(detail('验证阻断', 'challenge')), findsOneWidget);
    expect(find.text('等待平台确认 · 已核对 19 / 19'), findsOneWidget);
    expect(find.text('查看平台页面'), findsOneWidget);
    final applied = actions('applyGrades').single.arguments as Map;
    read = () async => jsonEncode({'total': rows.length, ...applied});
    await tester.tap(find.text('重试'));
    await tick(tester);
    checkPortal(tester);
    expect(find.text('等级提交结果待核对，未重复提交'), findsOneWidget);
    expect(methods(), [
      'open',
      'roster',
      'applyGrades',
      'confirmGrades',
      'roster',
    ]);
  }, variant: android);

  testWidgets('网页先切换到评分页，迟到的提交结果不覆盖新页面或丢失评分方案', (tester) async {
    final pending = Completer<Map<String, Object>>();
    confirmGrades = () => pending.future;
    await open(tester, studentId: '');
    await stage(tester, 'grades');
    await approveGrades(tester);
    expect(actions('confirmGrades'), hasLength(1));
    await stage(tester, 'rubric');
    checkRubric(0, 100);
    pending.complete({'status': 'left_grades'});
    await tick(tester);
    expect(find.text('全部课程评价已完成'), findsOneWidget);
    checkPortal(tester);
    expect(actions('applyRubric'), hasLength(1));
    expect(actions('submitRubric').single.arguments, isNull);
    expect(actions('advanceRubric'), hasLength(1));
  }, variant: android);

  testWidgets('补齐最后一行后平台直接锁定，不发起网页确认', (tester) async {
    applyGrades = () async => {
      'status': 'done',
      'count': rows.length,
      'detail': 'locked',
    };
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    expect(methods(), ['open', 'roster', 'applyGrades']);
    expect(find.text('正在等待课程评分'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    await stage(tester, 'rubric');
    checkRubric(0, 100);
  }, variant: android);

  testWidgets('倒计时提示结束后只读锁定名单，不反复读取或提交等级', (tester) async {
    read = () async => actions('roster').length <= 13
        ? '{"waiting":"notice"}'
        : jsonEncode({
            'total': 1,
            'excellent': 0,
            'state': 'locked',
            'rows': [
              {...rows.first, 'grade': '良好'},
            ],
          });
    await open(tester);
    await stage(tester, 'grades');
    for (var i = 0; i < 13; i++) {
      await tick(tester, 400);
    }
    await stage(tester, 'grades');
    await tick(tester, 1000);
    expect(actions('roster'), hasLength(14));
    expect(find.text('确认评分并提交'), findsOneWidget);
    await tester.tap(find.text('确认并提交'));
    await tick(tester, 200);
    expect(find.text('正在等待课程评分'), findsOneWidget);
    expect(actions('applyGrades'), isEmpty);
    expect(actions('confirmGrades'), isEmpty);
    await stage(tester, 'rubric');
    checkRubric(0, 89);
  }, variant: android);

  testWidgets('不关闭页面跨学期时，同名课程不能复用上学期的内存或存储方案', (tester) async {
    final starts = AcademicCalendar.termStartDates;
    final saved = Map.of(starts);
    addTearDown(() => starts.addAll(saved));
    starts[AcademicCalendar.latestTerm] = DateTime(2200);
    starts[AcademicCalendar.terms[1]] = DateTime(2000);
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    checkWaitingForRubric(tester);
    starts[AcademicCalendar.latestTerm] = DateTime(2001);
    await stage(tester, 'rubric');
    expect(actions('applyRubric'), isEmpty);
    expect(actions('submitRubric'), isEmpty);
    expect(find.text('学期已切换，请重新打开教学评价'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    expect(find.text('查看平台页面'), findsOneWidget);
  }, variant: android);

  for (final state in ['locked', 'filled']) {
    testWidgets('等级已选完（$state）应用内提示，保留逐课评分方案', (tester) async {
      final locked = state == 'locked';
      read = () async => jsonEncode({
        'total': 2,
        'excellent': 1,
        'state': state,
        'locked': locked,
        'confirmEnabled': !locked,
        'rows': [
          {...rows[0], 'grade': '优秀', 'locked': locked},
          {...rows[1], 'grade': '良好', 'locked': locked},
        ],
      });
      await open(tester);
      await stage(tester, 'grades');
      await stage(tester, 'grades');
      expect(methods(), ['open', 'roster']);
      expect(activity, isEmpty);
      expect(find.text(locked ? '确认评分并提交' : '确认等级并提交'), findsOneWidget);
      checkPortal(tester);
      expect(actions('applyGrades'), isEmpty);
      await tick(tester, 350);
      applyGrades = () async => {'status': 'done', 'count': 2};
      await tester.tap(find.text('确认并提交'));
      await tick(tester, 200);
      expect(actions('confirmGrades'), hasLength(locked ? 0 : 1));
      submitRubric = () async => {
        'status': actions('submitRubric').length == 1
            ? 'next'
            : 'submitted_current',
      };
      await stage(tester, 'rubric');
      checkRubric(0, 100);
      // SPA 在下一次读表时可能仍然渲染上一位教师。
      await tick(tester, 400);
      expect(actions('applyRubric'), hasLength(1));
      expect(actions('submitRubric'), hasLength(1));
      rubric = () async => rubricFor(1);
      await tick(tester, 400);
      checkRubric(1, 89);
      expect(find.text('全部课程评价已完成'), findsOneWidget);
      expect(actions('applyGrades'), hasLength(locked ? 0 : 1));
    }, variant: android);
  }

  testWidgets('中断后手动改分，旧版完整名单回读保留 99 分，返回同一课程不重复填', (tester) async {
    applyGrades = () async => {'status': 'interrupted', 'count': 0};
    await open(tester, studentId: '');
    await stage(tester, 'grades');
    await approveGrades(tester);
    await tap(tester, find.text('99 分').first);
    applyGrades = () async => {'status': 'done', 'count': 19};
    await tester.tap(find.text('一键填写'));
    await approveGrades(tester);
    final applied = actions('applyGrades').last.arguments as Map;
    read = () async => jsonEncode({'total': rows.length, ...applied});
    submitRubric = () async => {'status': 'next'};
    await stage(tester, 'rubric');
    checkRubric(0, 99);
    await stage(tester, 'grades');
    expect(find.text('确认等级并提交'), findsOneWidget);
    expect(find.byType(TeachingSelectionPanel), findsNothing);
    await stage(tester, 'rubric');
    for (var i = 0; i < 52; i++) {
      await tick(tester, 350);
    }
    expect(actions('applyRubric'), hasLength(1));
    expect(actions('submitRubric'), hasLength(1));
    checkPortal(tester, visible: true);
    expect(find.textContaining('平台仍显示上一门课程'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    expect(actions('applyGrades'), hasLength(2));
    expect(actions('confirmGrades'), hasLength(1));
  }, variant: android);

  testWidgets('部分锁定时自动补足剩余名额，保留锁定等级', (tester) async {
    read = () async => jsonEncode({
      'total': 3,
      'excellent': 2,
      'state': 'partial_locked',
      'locked': false,
      'confirmEnabled': true,
      'rows': [
        {...rows[0], 'grade': '优秀', 'locked': true},
        {...rows[1], 'grade': '', 'locked': false},
        {...rows[2], 'grade': '良好', 'locked': true},
      ],
    });
    applyGrades = () async => {'status': 'done', 'count': 3};
    confirmGrades = () async => {'status': 'left_grades'};
    await open(tester);
    await stage(tester, 'grades');
    expect(methods(), ['open', 'roster']);
    expect(dialogText('教师 0'), findsOneWidget);
    expect(dialogText('教师 1'), findsOneWidget);
    expect(dialogText('教师 2'), findsNothing);
    await approveGrades(tester);
    expect(actions('applyGrades').single.arguments, {
      'excellent': 2,
      'rows': [
        {...rows[0], 'grade': '优秀'},
        {...rows[1], 'grade': '优秀'},
        {...rows[2], 'grade': '良好'},
      ],
    });
    expect(actions('confirmGrades'), hasLength(1));
    checkWaitingForRubric(tester);
    expect(find.byType(TeachingSelectionPanel), findsNothing);
    await stage(tester, 'rubric');
    expect(actions('submitRubric'), hasLength(1));
    expect(find.text('全部课程评价已完成'), findsOneWidget);
  }, variant: android);

  testWidgets('等级提交后自动评分，直接切课或主动切换教师直至全部完成，重进须点选', (tester) async {
    read = () async => jsonEncode({
      'total': 3,
      'excellent': 2,
      // 第一、二门同课程不同教师；第一、三门同教师不同课程。
      'rows': [rows[0], rows[15], rows[18]],
    });
    applyGrades = () async => {'status': 'done', 'count': 3};
    submitRubric = () async => {
      'status': actions('submitRubric').length == 1
          ? 'next'
          : 'submitted_current',
    };
    advanceRubric = () async => {
      'status': actions('advanceRubric').length == 1 ? 'advanced' : 'all_done',
    };
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    checkWaitingForRubric(tester);
    await stage(tester, 'rubric');
    checkPortal(tester);
    checkRubric(0, 100);
    rubric = () async => rubricFor(15);
    await tick(tester, 400);
    checkPortal(tester);
    checkRubric(15, 100);
    rubric = () async => rubricFor(18);
    await tick(tester, 400);
    checkPortal(tester);
    checkRubric(18, 89);
    expect(find.text('全部课程评价已完成'), findsOneWidget);
    expect(find.text('已完成 3 门课程'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    expect(methods(), [
      'open',
      'roster',
      'applyGrades',
      'confirmGrades',
      'rubric',
      'applyRubric',
      'submitRubric',
      'rubric',
      'applyRubric',
      'submitRubric',
      'advanceRubric',
      'rubric',
      'applyRubric',
      'submitRubric',
      'advanceRubric',
    ]);
    expect(
      actions('submitRubric').map((c) => c.arguments),
      everyElement(isNull),
    );
    expect(
      actions('advanceRubric').map((c) => c.arguments),
      everyElement(isNull),
    );
    final old = actions('applyRubric').last.arguments;
    final readCount = actions('rubric').length;
    await back(tester);
    await enter(tester);
    await stage(tester, 'rubric');
    expect(actions('rubric').length, greaterThan(readCount));
    expect(actions('applyRubric'), hasLength(3));
    expect(actions('submitRubric'), hasLength(3));
    await tap(tester, find.text('自动填写并提交'));
    expect(actions('applyRubric'), hasLength(4));
    checkRubric(18, 89);
    expect(actions('applyRubric').last.arguments, old);
    if (teachingDiagnosticsEnabled) {
      final log = await logText(tester);
      expect(log, contains('[rubric_done]'));
      for (final text in [student, '教师 0', '课程 0', '未知教师', '未匹配课程']) {
        expect(log, isNot(contains(text)));
      }
    }
  }, variant: android);

  testWidgets('未知题目和错配课程教师不得填写或提交', (tester) async {
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    for (final invalid in [
      null,
      '{}',
      jsonEncode({
        ...rows.first,
        'maxima': [5, 10],
      }),
      jsonEncode({
        ...rows.first,
        'maxima': [20, 20, 20, 20, 20],
      }),
      jsonEncode({...rows.first, 'teacher': '未知教师', 'maxima': maxima}),
      jsonEncode({...rows.first, 'course': '未匹配课程', 'maxima': maxima}),
    ]) {
      rubric = () async => invalid;
      final before = actions('rubric').length;
      await stage(tester, 'rubric');
      expect(actions('rubric').length, greaterThan(before));
      expect(actions('applyRubric'), isEmpty);
      expect(actions('submitRubric'), isEmpty);
    }
  }, variant: android);

  testWidgets('满分先提交弹出理由框，自动沿用同一方案补填后再提交', (tester) async {
    applyRubric = () async => {
      'status': actions('applyRubric').length == 1 ? 'reason_pending' : 'done',
      'count': maxima.length,
    };
    submitRubric = () async => {
      'status': actions('submitRubric').length == 1
          ? 'reason_pending'
          : 'submitted_current',
    };
    await startRubric(tester);
    checkPortal(tester);
    checkRubric(0, 100);
    expect(methods().where((name) => name.endsWith('Rubric')), [
      'applyRubric',
      'submitRubric',
      'applyRubric',
      'submitRubric',
      'advanceRubric',
    ]);
    expect(
      actions('applyRubric').last.arguments,
      actions('applyRubric').first.arguments,
    );
    expect(find.text('全部课程评价已完成'), findsOneWidget);
  }, variant: android);

  testWidgets('同一课程满分理由最多自动补填一次，重复通知不重复提交', (tester) async {
    submitRubric = () async => {
      'status': actions('submitRubric').length <= 2
          ? 'reason_pending'
          : 'submitted_current',
    };
    await startRubric(tester);
    await stage(tester, 'rubric');
    await tick(tester, 1500);
    checkPortal(tester);
    expect(actions('applyRubric'), hasLength(2));
    expect(actions('submitRubric'), hasLength(2));
    expect(actions('advanceRubric'), isEmpty);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('查看平台页面'), findsOneWidget);
    expect(find.text('全部课程评价已完成'), findsNothing);
  }, variant: android);

  testWidgets('提交评分受阻显示安全原因，只有点重试才会重试，只有点查看才露出平台', (tester) async {
    submitRubric = () async => {'status': 'blocked', 'detail': 'disabled'};
    await startRubric(tester);
    await stage(tester, 'rubric');
    checkPortal(tester);
    expect(find.text(detail('操作暂不可用', 'disabled')), findsOneWidget);
    expect(actions('submitRubric'), hasLength(1));
    expect(actions('advanceRubric'), isEmpty);
    for (final status in ['missing', 'disabled']) {
      submitRubric = () async => {
        'status': status,
        'detail': 'unsafe placeholder',
      };
      final count = actions('submitRubric').length;
      await tester.tap(find.text('重试'));
      await tick(tester);
      checkPortal(tester);
      expect(actions('submitRubric'), hasLength(count + 1));
      expect(find.textContaining('unsafe'), findsNothing);
      expect(
        find.text(
          detail(status == 'missing' ? '未找到唯一的提交按钮' : '操作暂不可用', status),
        ),
        findsOneWidget,
      );
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('查看平台页面'), findsOneWidget);
    }
    await tap(tester, find.text('查看平台页面'));
    checkPortal(tester, visible: true);
    expect(creations, hasLength(1));
    expect(actions('advanceRubric'), isEmpty);
  }, variant: android);

  testWidgets('提交后教师尚未切换，重试只切换教师，不重复填写或提交', (tester) async {
    submitRubric = () async => {'status': 'submitted_current'};
    advanceRubric = () async => {'status': 'blocked', 'detail': 'obstructed'};
    await startRubric(tester);
    checkPortal(tester);
    expect(actions('advanceRubric'), hasLength(1));
    expect(find.text('全部课程评价已完成'), findsNothing);
    advanceRubric = () async => {'status': 'all_done'};
    await tap(tester, find.text('重试'));
    expect(actions('applyRubric'), hasLength(1));
    expect(actions('submitRubric'), hasLength(1));
    expect(actions('advanceRubric'), hasLength(2));
    expect(find.text('全部课程评价已完成'), findsOneWidget);
    checkPortal(tester);
  }, variant: android);

  testWidgets('评分提交中先离开答卷，不以首页或迟到的回执冒充全部完成', (tester) async {
    final pending = Completer<Map<String, Object>>();
    submitRubric = () => pending.future;
    await startRubric(tester);
    await stage(tester, 'home');
    pending.complete({'status': 'done'});
    await tick(tester, 750);
    await stage(tester, 'other');
    checkPortal(tester);
    expect(actions('submitRubric'), hasLength(1));
    expect(actions('findSurvey'), isEmpty);
    expect(find.text('全部课程评价已完成'), findsNothing);
  }, variant: android);

  testWidgets('中断后未选满不能重试；切页丢弃旧控件，无成功方案时不写评分', (tester) async {
    applyGrades = () async => {'status': 'interrupted', 'count': 0};
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    await tap(tester, find.byType(Checkbox).first);
    final button = find.ancestor(
      of: find.text('一键填写'),
      matching: find.byType(FilledButton),
    );
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await stage(tester, 'rubric');
    expect(find.byType(TeachingSelectionPanel), findsNothing);
    expect(actions('rubric'), isNotEmpty);
    final fill = find.text('填写评分').hitTestable();
    if (fill.evaluate().isNotEmpty) await tap(tester, fill);
    expect(actions('applyRubric'), isEmpty);
    expect(actions('applyGrades'), hasLength(1));
  }, variant: android);

  testWidgets('等级和细则须完整回读，数量不足不能报告成功或记为已填方案', (tester) async {
    read = () async => jsonEncode({
      'total': 1,
      'excellent': 0,
      'rows': [rows.first],
    });
    applyGrades = () async => {'status': 'done', 'count': 0};
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    expect(actions('confirmGrades'), isEmpty);
    expect(actions('applyGrades').single.arguments, {
      'excellent': 0,
      'rows': [
        {...rows.first, 'grade': '良好'},
      ],
    });
    expect(find.byType(TeachingSelectionPanel), findsOneWidget);
    expect(find.textContaining('填写中断'), findsOneWidget);
    expect(find.text('一键填写').hitTestable(), findsOneWidget);
    await stage(tester, 'rubric');
    final fill = find.text('填写评分').hitTestable();
    if (fill.evaluate().isNotEmpty) await tap(tester, fill);
    expect(actions('applyRubric'), isEmpty);
    applyGrades = () async => {'status': 'done', 'count': 1};
    await stage(tester, 'grades');
    await approveGrades(tester);
    expect(actions('confirmGrades'), hasLength(1));
    applyRubric = () async => {'status': 'done', 'count': maxima.length - 1};
    await stage(tester, 'rubric');
    expect(actions('applyRubric'), hasLength(1));
    expect(actions('submitRubric'), isEmpty);
    expect(find.text('全部课程评价已完成'), findsNothing);
    if (teachingDiagnosticsEnabled) {
      final log = await logText(tester);
      expect(log, contains('[grades_interrupted]'));
      expect(log, contains('[rubric_interrupted]'));
      expect(log, isNot(contains('[rubric_done]')));
    }
  }, variant: android);

  testWidgets('已有未知或超额等级不允许填写', (tester) async {
    await open(tester);
    for (final grade in ['合格', '优秀']) {
      read = () async => jsonEncode({
        'total': 1,
        'excellent': 0,
        'rows': [
          {...rows.first, 'grade': grade},
        ],
      });
      await stage(tester, 'grades');
      expect(find.byType(TeachingSelectionPanel), findsNothing);
      await stage(tester, 'home');
    }
    expect(actions('applyGrades'), isEmpty);
  }, variant: android);

  testWidgets('空行不足以补满优秀时提示重试，不覆盖已有良好', (tester) async {
    read = () async => jsonEncode({
      'total': 2,
      'excellent': 2,
      'state': 'editable',
      'rows': [
        {...rows[0], 'grade': '良好'},
        rows[1],
      ],
    });
    await open(tester);
    await stage(tester, 'grades');
    expect(methods(), ['open', 'roster']);
    expect(find.text('请核对优秀人数'), findsOneWidget);
    checkPortal(tester);
    expect(find.text('重试'), findsOneWidget);
  }, variant: android);

  testWidgets('提交暂不可用时仍保留可编辑的已有等级，按名单顺序自动补齐空行', (tester) async {
    read = () async => jsonEncode({
      'total': 4,
      'excellent': 2,
      'state': 'editable',
      'confirmEnabled': false,
      'rows': [
        {...rows[0], 'grade': '良好'},
        rows[1],
        rows[2],
        {...rows[3], 'grade': '优秀'},
      ],
    });
    applyGrades = () async => {'status': 'done', 'count': 4};
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    expect(actions('applyGrades').single.arguments, {
      'excellent': 2,
      'rows': [
        {...rows[0], 'grade': '良好'},
        {...rows[1], 'grade': '优秀'},
        {...rows[2], 'grade': '良好'},
        {...rows[3], 'grade': '优秀'},
      ],
    });
    expect(find.byType(TeachingSelectionPanel), findsNothing);
    checkWaitingForRubric(tester);
  }, variant: android);

  testWidgets('未知弹窗直接露出网页并显示短标签，读取名单后须重新确认', (tester) async {
    applyGrades = () async => {
      'status': 'blocked',
      'count': 0,
      'detail': 'dialog',
      'reason': 'precheck',
    };
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    await stage(tester, 'grades');
    expect(methods(), ['open', 'roster', 'applyGrades', 'pageInfo']);
    expect(find.textContaining('弹窗阻断'), findsOneWidget);
    expect(find.textContaining('按钮：确定、取消'), findsOneWidget);
    expect(find.byType(TeachingSelectionPanel), findsNothing);
    checkPortal(tester, visible: true);
    expect(find.text('读取名单'), findsOneWidget);
    // 重读时平台已锁定两行，优先于刚才保存的草稿。
    read = () async => jsonEncode({
      'total': rows.length,
      'excellent': 6,
      'state': 'partial_locked',
      'rows': [
        {...rows.first, 'grade': '良好', 'locked': true},
        ...rows.getRange(1, rows.length - 1),
        {...rows.last, 'grade': '优秀', 'locked': true},
      ],
    });
    applyGrades = () async => {'status': 'done', 'count': 19};
    await tester.tap(find.text('读取名单'));
    await tick(tester);
    expect(actions('roster'), hasLength(2));
    expect(actions('applyGrades'), hasLength(1));
    expect(actions('confirmGrades'), isEmpty);
    await approveGrades(tester);
    expect(actions('applyGrades'), hasLength(2));
    final retried = actions('applyGrades').last.arguments as Map;
    final updated = (retried['rows'] as List).cast<Map>();
    expect(updated.first['grade'], '良好');
    expect(updated.last['grade'], '优秀');
    expect(actions('confirmGrades'), hasLength(1));
    checkWaitingForRubric(tester);
  }, variant: android);

  testWidgets('名额阻断时仅点查看平台页面才显示原网页', (tester) async {
    applyGrades = () async => {
      'status': 'blocked',
      'count': 0,
      'detail': 'quota',
    };
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    checkPortal(tester);
    expect(find.text(detail('名额不足', 'quota')), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    await tap(tester, find.text('查看平台页面'));
    checkPortal(tester, visible: true);
    expect(find.text('读取名单'), findsOneWidget);
    expect(creations, hasLength(1));
    expect(methods(), ['open', 'roster', 'applyGrades']);
  }, variant: android);

  testWidgets('已选一门优秀计入进度，桥接层因验证中断也显示具体原因', (tester) async {
    read = () async => jsonEncode({
      'total': rows.length,
      'excellent': 6,
      'rows': [
        ...rows.take(18),
        {...rows.last, 'grade': '优秀'},
      ],
    });
    final pending = Completer<Map<String, Object>>();
    applyGrades = () => pending.future;
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    expect(find.text('1 / 19'), findsOneWidget);
    final plan = actions('applyGrades').single.arguments as Map;
    final grades = (plan['rows'] as List).cast<Map>().map((r) => r['grade']);
    expect(grades.last, '优秀');
    expect(grades.take(18).where((g) => g == '优秀'), hasLength(5));
    pending.complete({
      'status': 'interrupted',
      'count': 1,
      'detail': 'challenge',
    });
    await tick(tester);
    checkPortal(tester);
    expect(find.text(detail('验证阻断', 'challenge')), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('查看平台页面'), findsOneWidget);
    expect(actions('confirmGrades'), isEmpty);
  }, variant: android);

  testWidgets('阻断提示不显示非法 detail', (tester) async {
    applyGrades = () async => {
      'status': 'blocked',
      'count': 0,
      'detail': 'sensitive placeholder',
      'reason': 'sensitive placeholder',
    };
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    checkPortal(tester);
    expect(find.textContaining('sensitive'), findsNothing);
    expect(find.text('重试'), findsOneWidget);
    expect(actions('confirmGrades'), isEmpty);
  }, variant: android);

  String preselected() => jsonEncode({
    'total': 19,
    'excellent': 6,
    'rows': [
      for (var i = 0; i < rows.length; i++)
        {
          ...rows[i],
          'grade': i < 6
              ? '优秀'
              : i == 6
              ? '良好'
              : '',
        },
    ],
  });

  testWidgets('保留平台部分等级，重复通知只执行一次，中断才显示手动重试', (tester) async {
    read = () async => preselected();
    final pending = Completer<Map<String, Object>>();
    applyGrades = () => pending.future;
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    expect(find.byType(TeachingSelectionPanel), findsNothing);
    checkPortal(tester);
    expect(find.text('正在自动填写等级'), findsOneWidget);
    await stage(tester, 'grades');
    expect(actions('roster'), hasLength(1));
    expect(actions('applyGrades'), hasLength(1));
    pending.complete({'status': 'interrupted', 'count': 7});
    await tick(tester, 450);
    expect(find.text('优秀 6 / 6'), findsOneWidget);
    expect(find.text('一键填写'), findsOneWidget);
    applyGrades = () async => {'status': 'done', 'count': 19};
    await tester.tap(find.text('一键填写'));
    await approveGrades(tester);
    expect(actions('applyGrades'), hasLength(2));
    expect(actions('confirmGrades'), hasLength(1));
    expect(find.byType(TeachingSelectionPanel), findsNothing);
  }, variant: android);

  testWidgets('中断后同一等级页的重复通知保留用户调整的分数和未保存评语', (tester) async {
    applyGrades = () async => {'status': 'interrupted', 'count': 0};
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    await tap(tester, find.text('99 分').first);
    final panel = find.byType(TeachingSelectionPanel);
    final before = tester.widget<TeachingSelectionPanel>(panel).plan;
    before.updateReview(before.pending.first.id, comment: '我的评语');
    await stage(tester, 'grades');
    final after = tester.widget<TeachingSelectionPanel>(panel).plan;
    expect(after.entryFor(after.pending.first.id).score, 99);
    expect(after.entryFor(after.pending.first.id).comment, '我的评语');
    expect(actions('applyGrades'), hasLength(1));
  }, variant: android);

  testWidgets('填写和提交评分显示原生进度，重复通知不重复写入，暂停后迟到结果不再切课', (tester) async {
    read = () async => preselected();
    final pending = Completer<Map<String, Object>>();
    final submitting = Completer<Map<String, Object>>();
    applyRubric = () => pending.future;
    submitRubric = () => submitting.future;
    await startRubric(tester);
    expect(actions('applyRubric'), hasLength(1));
    checkPortal(tester);
    expect(find.text('正在自动填写评分'), findsOneWidget);
    await emit('progress', {
      'kind': 'rubric',
      'count': 3,
      'total': maxima.length,
    });
    await stage(tester, 'rubric');
    expect(find.text('3 / ${maxima.length}'), findsOneWidget);
    pending.complete({'status': 'done', 'count': maxima.length});
    await tick(tester, 350);
    checkPortal(tester);
    expect(find.text('正在提交评分'), findsOneWidget);
    expect(find.text('${maxima.length} / ${maxima.length}'), findsOneWidget);
    await stage(tester, 'rubric');
    await tester.tap(find.text('暂停填写'));
    await tick(tester);
    submitting.complete({'status': 'submitted_current'});
    await tick(tester, 500);
    expect(actions('applyRubric'), hasLength(1));
    expect(actions('submitRubric'), hasLength(1));
    expect(actions('cancelWork'), hasLength(1));
    expect(actions('advanceRubric'), isEmpty);
    expect(find.text('继续填写'), findsOneWidget);
  }, variant: android);

  testWidgets('等级进度与暂停：调用一次取消，迟到的成功不能启用细则自动填写', (tester) async {
    read = () async => preselected();
    final pending = Completer<Map<String, Object>>();
    applyGrades = () => pending.future;
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    await emit('progress', {'kind': 'grades', 'count': 7, 'total': 19});
    await tick(tester);
    expect(find.textContaining('7 / 19'), findsOneWidget);
    for (final progress in [
      {'kind': 'rubric', 'count': 8, 'total': 19},
      {'kind': 'grades', 'count': 8, 'total': 20},
      {'kind': 'grades', 'count': 6, 'total': 19},
      {'kind': 'grades', 'count': 20, 'total': 19},
    ]) {
      await emit('progress', progress);
    }
    await tick(tester);
    expect(find.textContaining('7 / 19'), findsOneWidget);
    await tester.tap(find.text('暂停填写'));
    await tick(tester);
    expect(actions('cancelWork'), hasLength(1));
    pending.complete({'status': 'done', 'count': 19});
    await tick(tester, 400);
    expect(actions('confirmGrades'), isEmpty);
    await stage(tester, 'rubric');
    expect(actions('applyRubric'), isEmpty);
  }, variant: android);

  testWidgets('暂停后继续时重读部分已选的名单，自动沿用同一方案', (tester) async {
    final pending = Completer<Map<String, Object>>();
    applyGrades = () => pending.future;
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    final plan = actions('applyGrades').single.arguments;
    await tap(tester, find.text('暂停填写'));
    pending.complete({'status': 'interrupted', 'count': 7});
    read = () async => preselected();
    applyGrades = () async => {'status': 'done', 'count': 19};
    await tester.tap(find.text('继续填写'));
    await tick(tester);
    expect(actions('roster'), hasLength(2));
    expect(actions('applyGrades').map((call) => call.arguments), [plan, plan]);
    expect(find.byType(TeachingSelectionPanel), findsNothing);
    expect(actions('confirmGrades'), hasLength(1));
    checkWaitingForRubric(tester);
  }, variant: android);

  testWidgets('继续时每行都已锁定，即使没有整体状态也不再次写入', (tester) async {
    read = () async => preselected();
    final pending = Completer<Map<String, Object>>();
    applyGrades = () => pending.future;
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    await tap(tester, find.text('暂停填写'));
    pending.complete({'status': 'interrupted', 'count': 7});
    final plan = actions('applyGrades').single.arguments as Map;
    read = () async => jsonEncode({
      'total': rows.length,
      'excellent': plan['excellent'],
      'rows': [
        for (final row in (plan['rows'] as List).cast<Map>())
          {...row, 'locked': true},
      ],
    });
    await tester.tap(find.text('继续填写'));
    await tick(tester);
    expect(find.text('正在等待课程评分'), findsOneWidget);
    expect(find.text('选择优秀'), findsNothing);
    expect(find.text('确认等级并提交'), findsNothing);
    expect(actions('applyGrades'), hasLength(1));
    expect(actions('confirmGrades'), isEmpty);
  }, variant: android);

  for (final locked in [true, false]) {
    testWidgets('提交等级途中暂停，继续时处理提示并核对锁定状态 $locked，不重发', (tester) async {
      final pending = Completer<Map<String, Object>>();
      confirmGrades = () => pending.future;
      await open(tester);
      await stage(tester, 'grades');
      await approveGrades(tester);
      await tap(tester, find.text('暂停填写'));
      pending.complete({'status': 'submitted'});
      final plan = actions('applyGrades').single.arguments as Map;
      var reads = 0;
      read = () async {
        if (actions('roster').last.arguments != null) {
          return '{"waiting":"entering_rubric"}';
        }
        if (++reads == 1) return '{"waiting":"notice"}';
        return jsonEncode({
          ...plan,
          'total': rows.length,
          'state': locked ? 'locked' : 'filled',
          'locked': locked,
          'completed': locked,
        });
      };
      await tester.tap(find.text('继续填写'));
      await tick(tester);
      await tick(tester, 400);
      await tick(tester, 700);
      checkPortal(tester);
      expect(actions('applyGrades'), hasLength(1));
      expect(actions('confirmGrades'), hasLength(1));
      if (locked) {
        expect(actions('roster').last.arguments, {'advance': true});
        await stage(tester, 'rubric');
        expect(actions('submitRubric'), hasLength(1));
      } else {
        expect(actions('roster').where((m) => m.arguments != null), isEmpty);
        expect(find.textContaining('未重复提交'), findsOneWidget);
      }
    }, variant: android);
  }

  testWidgets('退到后台暂停，返回不自动写；继续前重读名单，课程变化需重新选择', (tester) async {
    read = () async => preselected();
    final pending = Completer<Map<String, Object>>();
    applyGrades = () => pending.future;
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tick(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    pending.complete({'status': 'interrupted', 'count': 3});
    await tick(tester, 700);
    expect(actions('cancelWork'), hasLength(1));
    expect(actions('applyGrades'), hasLength(1));
    expect(find.text('继续填写'), findsOneWidget);
    read = () async => jsonEncode({
      'total': 19,
      'excellent': 6,
      'rows': [
        {...rows.first, 'course': '替换课程'},
        ...rows.skip(1),
      ],
    });
    await tap(tester, find.text('继续填写'));
    expect(actions('roster'), hasLength(2));
    expect(actions('applyGrades'), hasLength(1));
    expect(find.text('替换课程'), findsOneWidget);
    expect(find.text('优秀 0 / 6'), findsOneWidget);
  }, variant: android);

  testWidgets('无效名单、异常、超时不写，迟到结果不覆盖新阶段；断网可重新打开', (tester) async {
    await open(tester);
    for (final result in [null, '{', '{"total":19,"excellent":6,"rows":[]}']) {
      read = () async => result;
      await stage(tester, 'grades');
      expect(find.byType(TeachingSelectionPanel), findsNothing);
      await stage(tester, 'home');
    }
    read = () async => throw PlatformException(code: 'offline');
    await stage(tester, 'grades');
    await stage(tester, 'home');
    final pending = Completer<String?>();
    read = () => pending.future;
    await stage(tester, 'grades');
    await tick(tester, 12000);
    expect(find.byType(TeachingSelectionPanel), findsNothing);
    await stage(tester, 'home');
    pending.complete(payload);
    await tick(tester);
    expect(find.byType(TeachingSelectionPanel), findsNothing);
    expect(actions('roster').length, greaterThanOrEqualTo(5));
    expect(actions('applyGrades'), isEmpty);
    await emit('failed');
    await tester.pumpAndSettle();
    expect(find.text('重新打开'), findsOneWidget);
    await tester.tap(find.text('重新打开'));
    await tick(tester, 400);
    expect(creations, hasLength(2));
    expect(creations.last, creations.first);
    await emit('ready');
    await tick(tester);
    expect(actions('open'), hasLength(2));
  }, variant: android);

  testWidgets('读取出错只记录匿名结构，名单未就绪不能执行', (tester) async {
    read = () async => jsonEncode({
      'error': 'row',
      'total': 19,
      'excellent': 6,
      'choices': 19,
      'fields': 3,
      'row': 2,
      'depth': 1,
      'extra': 'sensitive-placeholder',
    });
    await open(tester);
    await stage(tester, 'grades');
    expect(find.byType(TeachingSelectionPanel), findsNothing);
    if (teachingDiagnosticsEnabled) {
      final log = await logText(tester);
      expect(log, contains('[roster_row] 数量 2'));
      expect(log, contains('[roster_total] 数量 19 名额 6'));
      expect(log, isNot(contains('sensitive-placeholder')));
    }
    expect(actions('applyGrades'), isEmpty);
  }, variant: android);

  testWidgets('读取期间离开，不显示延迟返回的名单', (tester) async {
    final pending = Completer<String?>();
    read = () => pending.future;
    await open(tester);
    await stage(tester, 'grades');
    expect(actions('roster'), hasLength(1));
    checkPortal(tester);
    await back(tester);
    pending.complete(payload);
    await tester.pumpAndSettle();
    expect(find.byType(TeachingEvaluationPage), findsNothing);
    expect(find.byType(TeachingSelectionPanel), findsNothing);
    expect(actions('applyGrades'), isEmpty);
    expect(disposed, 1);
  }, variant: android);

  testWidgets('加载超时后销毁原网页，不显示填表操作', (tester) async {
    await open(tester, ready: false);
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('重新打开'), findsOneWidget);
    expect(find.text('选择优秀'), findsNothing);
    expect(disposed, 1);
    expect(methods(), ['open']);
  }, variant: android);

  testWidgets('默认共享 WebView 不恢复其他平台账号的已确认方案', (tester) async {
    await open(tester);
    await stage(tester, 'grades');
    await approveGrades(tester);
    await back(tester);
    await enter(tester, ready: false);
    await emit('sharedSession', true);
    await emit('ready');
    await stage(tester, 'rubric');
    expect(find.text('当前课程没有匹配的等级方案'), findsOneWidget);
    expect(find.text('继续上次的评分方案'), findsNothing);
    expect(actions('applyRubric'), isEmpty);
    expect(actions('submitRubric'), isEmpty);
    checkPortal(tester);
  }, variant: android);

  testWidgets('系统 WebView 不可用时提供手动浏览器入口', (tester) async {
    allowOpen = false;
    await open(tester);
    expect(find.text('用浏览器打开'), findsOneWidget);
    expect(find.text('选择优秀'), findsNothing);
    expect(disposed, 1);
    expect(calls, hasLength(1));
  }, variant: android);

  testWidgets('演示模式只用本地课程，绝不打开真实平台', (tester) async {
    await tester.pumpWidget(
      const DemoMode(child: MaterialApp(home: MorePage())),
    );
    await tester.tap(find.text('教学评价'));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsWidgets);
    expect(find.text('一键填写'), findsNothing);
    expect(find.byType(PlatformViewLink, skipOffstage: false), findsNothing);
    expect(find.text('填写评分'), findsNothing);
    expect(channels, isEmpty);
    expect(calls, isEmpty);
  }, variant: android);
}
