import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/teaching_login.dart';
import 'package:jizhicha/teaching_plan_store.dart';
import 'package:jizhicha/theme.dart';

// 区分 containsKey 与实际读取，确保进入页面不会取出凭据原文。
class _ReadTrackingMap extends MapBase<String, String> {
  final _data = <String, String>{};
  final reads = <Object?>[];

  @override
  String? operator [](Object? key) {
    reads.add(key);
    return _data[key];
  }

  @override
  bool containsKey(Object? key) => _data.containsKey(key);
  @override
  void operator []=(String key, String value) => _data[key] = value;
  @override
  void clear() => _data.clear();
  @override
  Iterable<String> get keys => _data.keys;
  @override
  String? remove(Object? key) => _data.remove(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const password = '  演练 "🌿" #&% +\$\\  ';
  const user = 'demo-A';
  const other = 'demo-B';
  final calls = <(String, String)>[];
  final copied = <Object?>[];
  late Map<String, String> data;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  String key(String id) =>
      'jizhicha.teaching.login.v1.${sha256.convert(utf8.encode(id))}';

  String nameKey(String id) => '${key(id)}.name';

  setUp(() {
    data = {};
    FlutterSecureStorage.setMockInitialValues(data);
    calls.clear();
    copied.clear();
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      // Flutter 的选区菜单会查询 hasStrings；不应读写任何剪贴板内容。
      if (call.method == 'Clipboard.hasStrings') return {'value': false};
      if (call.method.startsWith('Clipboard.')) copied.add(call.method);
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    expect(copied, isEmpty);
  });

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> open(
    WidgetTester tester, {
    String studentId = user,
    Future<String?> Function(String, String)? fill,
    double scale = 1,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showTeachingLogin(
                context,
                studentId: studentId,
                fill:
                    fill ??
                    (name, pass) async {
                      calls.add((name, pass));
                      return null;
                    },
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, find.text('打开'));
    expect(find.text('湖南科技学院'), findsOneWidget);
  }

  final fields = find.byType(TextField);
  final button = find.text('填入登录页');
  final remember = find.text('保存在本机');

  Future<void> panel(
    WidgetTester tester, {
    String studentId = user,
    double scale = 1,
    Future<String?> Function(String, String)? fill,
  }) async {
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
          body: TeachingLoginPanel(
            studentId: studentId,
            fill:
                fill ??
                (name, pass) async {
                  calls.add((name, pass));
                  return null;
                },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('湖南科技学院'), findsOneWidget);
    expect(find.byTooltip('关闭'), findsNothing);
  }

  testWidgets('仅预读当前学号的显示名，点继续才读取密码；读到已删除的记录回到手输', (tester) async {
    final records = _ReadTrackingMap()
      ..[key(user)] = jsonEncode({
        'username': 'demo-platform',
        'password': password,
      })
      ..[nameKey(user)] = jsonEncode({'username': 'demo-platform'})
      ..[key(other)] = 'other-account';
    FlutterSecureStorage.setMockInitialValues(records);
    await panel(tester, studentId: ' $user ');
    expect(records.reads, [nameKey(user)]);
    expect(find.text('demo-platform'), findsOneWidget);
    expect(find.textContaining(password), findsNothing);
    expect(fields, findsNothing);
    expect(find.text('使用已存账号'), findsNothing);
    expect(calls, isEmpty);
    await tap(tester, find.text('继续验证'));
    expect(records.reads, [nameKey(user), key(user)]);
    expect(calls.single, ('demo-platform', password));
    expect(find.byType(TeachingLoginPanel), findsOneWidget);
    records.remove(key(user));
    await tap(tester, find.text('继续验证'));
    expect(find.text('本机账号已变更，请重新确认'), findsOneWidget);
    expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
    expect(calls, hasLength(1));
  });

  testWidgets('无用户名索引的旧凭据仍可一键使用，授权前不打开原始记录', (tester) async {
    final records = _ReadTrackingMap()
      ..[key(user)] = jsonEncode({'username': 'legacy', 'password': password});
    FlutterSecureStorage.setMockInitialValues(records);
    await panel(tester);
    expect(records.reads, [nameKey(user)]);
    expect(find.text('已保存在本机'), findsOneWidget);
    expect(find.text('legacy'), findsNothing);
    await tap(tester, find.text('继续验证'));
    expect(calls.single, ('legacy', password));
    expect(jsonDecode(records[nameKey(user)]!), {'username': 'legacy'});
    expect(find.textContaining(password), findsNothing);
    await panel(tester, studentId: other);
    expect(find.text('legacy'), findsNothing);
    await panel(tester);
    expect(find.text('legacy'), findsOneWidget);
    expect(records.reads.where((k) => k == key(user)), hasLength(1));
  });

  testWidgets('更换凭据后先更新预览，重新确认前不填写；取消编辑丢弃临时密码', (tester) async {
    data[key(user)] = jsonEncode({
      'username': 'new-platform',
      'password': password,
    });
    data[nameKey(user)] = jsonEncode({'username': 'old-platform'});
    await panel(tester);
    await tap(tester, find.text('继续验证'));
    expect(calls, isEmpty);
    expect(find.text('本机账号已变更，请重新确认'), findsOneWidget);
    expect(find.text('new-platform'), findsOneWidget);
    await tap(tester, find.text('编辑'));
    expect(
      tester.widget<TextField>(fields.first).controller!.text,
      'new-platform',
    );
    expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
    await tester.enterText(fields.last, 'temporary');
    await tap(tester, find.byTooltip('显示密码'));
    await tap(tester, find.text('取消编辑'));
    await tap(tester, find.text('编辑'));
    expect(tester.widget<TextField>(fields.last).obscureText, isTrue);
    expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
    await tap(tester, find.text('取消编辑'));
    await tap(tester, find.text('继续验证'));
    expect(calls.single, ('new-platform', password));
  });

  testWidgets('预览损坏时允许重试或手输，不显示存储异常与密码', (tester) async {
    data[key(user)] = jsonEncode({'username': 'demo', 'password': password});
    data[nameKey(user)] = data[key(user)]!;
    await panel(tester);
    expect(find.text('未能读取本机账号，请重新输入'), findsOneWidget);
    expect(find.textContaining(password), findsNothing);
    expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
    data[nameKey(user)] = jsonEncode({'username': 'demo'});
    await tap(tester, find.text('重新读取'));
    expect(find.text('demo'), findsOneWidget);
    expect(fields, findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('读取排队时切换学号，旧账号的密码不出库、回调不进新面板', (tester) async {
    final records = _ReadTrackingMap()
      ..[key(user)] = jsonEncode({'username': user, 'password': password})
      ..[nameKey(user)] = jsonEncode({'username': user});
    FlutterSecureStorage.setMockInitialValues(records);
    await panel(tester);
    final lag = Completer<void>();
    final before = TeachingStorageQueue.run(() => lag.future);
    await tester.tap(find.text('继续验证'));
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: TeachingLoginPanel(
            studentId: other,
            fill: (u, p) async {
              calls.add((u, p));
              return null;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    lag.complete();
    await before;
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(records.reads, isNot(contains(key(user))));
    expect(tester.widget<TextField>(fields.first).controller!.text, other);
    expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
  });

  testWidgets('读取超时恢复可操作状态，过期的授权不会在队列恢复后再取密码', (tester) async {
    final records = _ReadTrackingMap()
      ..[key(user)] = jsonEncode({'username': user, 'password': password})
      ..[nameKey(user)] = jsonEncode({'username': user});
    FlutterSecureStorage.setMockInitialValues(records);
    await panel(tester);
    final lag = Completer<void>();
    final before = TeachingStorageQueue.run(() => lag.future);
    await tester.tap(find.text('继续验证'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('未能读取本机账号，请重试'), findsOneWidget);
    lag.complete();
    await before;
    await tester.pumpAndSettle();
    expect(records.reads, [nameKey(user)]);
    expect(calls, isEmpty);
    await tap(tester, find.text('继续验证'));
    expect(calls.single, (user, password));
    expect(records.reads, [nameKey(user), key(user)]);
  });

  for (final deleting in [false, true]) {
    final verb = deleting ? '删除' : '保存';
    testWidgets('$verb排队超时会解锁，迟到的任务不落盘，不填入，能重新核对', (tester) async {
      data[key(user)] = jsonEncode({'username': 'original', 'password': 'old'});
      data[nameKey(user)] = jsonEncode({'username': 'original'});
      final initial = Map.of(data);
      await panel(tester);
      if (!deleting) {
        await tap(tester, find.text('编辑'));
        await tester.enterText(fields.first, 'replacement');
        await tester.enterText(fields.last, password);
        await tap(tester, remember);
      }
      final lag = Completer<void>();
      final before = TeachingStorageQueue.run(() => lag.future);
      final target = find.text(deleting ? '删除' : '继续验证');
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('$verb超时，结果待核对，请重新读取'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
      expect(find.text('重新读取'), findsOneWidget);
      lag.complete();
      await before;
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(data, initial);
      await tap(tester, find.text('重新读取'));
      expect(fields, findsNothing);
      expect(find.text('original'), findsOneWidget);
      expect(find.text('重新读取'), findsNothing);
      await tap(tester, find.text('继续验证'));
      expect(calls.single, ('original', 'old'));
    });

    testWidgets('$verb排队期间离开页面，旧任务不写凭据、不回调已卸载的页面', (tester) async {
      if (deleting) {
        data[key(user)] = jsonEncode({'username': user, 'password': password});
        data[nameKey(user)] = jsonEncode({'username': user});
      }
      final initial = Map.of(data);
      await panel(tester);
      if (!deleting) {
        await tester.enterText(fields.last, password);
        await tap(tester, remember);
      }
      final lag = Completer<void>();
      final before = TeachingStorageQueue.run(() => lag.future);
      await tester.tap(find.text(deleting ? '删除' : '继续验证'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      lag.complete();
      await before;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(calls, isEmpty);
      expect(data, initial);
    });
  }

  testWidgets('同一账号编辑后删除只清除本人的两条记录，重新进入不再展示旧账号', (tester) async {
    data[key(other)] = 'not-touched';
    data[nameKey(other)] = 'other-name';
    await panel(tester);
    await tester.enterText(fields.first, 'saved-name');
    await tester.enterText(fields.last, password);
    await tap(tester, remember);
    await tap(tester, find.text('继续验证'));
    expect(find.text('saved-name'), findsOneWidget);
    await tap(tester, find.text('编辑'));
    await tester.enterText(fields.first, 'updated-name');
    await tester.enterText(fields.last, 'new-value');
    await tap(tester, remember);
    await tap(tester, find.text('继续验证'));
    expect(find.text('updated-name'), findsOneWidget);
    expect(jsonDecode(data[nameKey(user)]!), {'username': 'updated-name'});
    await tap(tester, find.text('删除'));
    expect(data, {key(other): 'not-touched', nameKey(other): 'other-name'});
    await tester.pumpWidget(const SizedBox.shrink());
    await panel(tester);
    expect(tester.widget<TextField>(fields.first).controller!.text, user);
    expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
    expect(calls, [('saved-name', password), ('updated-name', 'new-value')]);
  });

  testWidgets('内嵌切换学号不复用输入，窄屏键盘弹起下可提交，成功清空密码', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(280, 480);
    addTearDown(tester.view.reset);
    await panel(tester, scale: 1.7);
    await tester.enterText(fields.last, 'old-value');
    await tap(tester, remember);
    await panel(tester, studentId: other, scale: 1.7);
    expect(tester.widget<TextField>(fields.first).controller!.text, other);
    expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    await tester.enterText(fields.last, password);
    tester.view.viewInsets = const FakeViewPadding(bottom: 190);
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('显示密码'));
    expect(tester.widget<TextField>(fields.last).obscureText, isFalse);
    await tap(tester, find.text('继续验证'));
    expect(calls.single, (other, password));
    expect(tester.widget<TextField>(fields.last).obscureText, isTrue);
    expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
    expect(data, isEmpty);
  });

  testWidgets('内嵌与旧弹层共用保存记录，连点只发起一次且失败可重试', (tester) async {
    final first = Completer<String?>();
    await panel(
      tester,
      fill: (name, pass) async {
        calls.add((name, pass));
        return first.future;
      },
    );
    await tester.enterText(fields.last, password);
    await tap(tester, remember);
    final verify = find.text('继续验证');
    await tester.ensureVisible(verify);
    await tester.pumpAndSettle();
    await tester.tap(verify);
    await tester.tap(verify);
    await tester.pumpAndSettle();
    expect(calls, [(user, password)]);
    expect(data.keys, unorderedEquals([key(user), nameKey(user)]));
    expect(jsonDecode(data[nameKey(user)]!), {'username': user});
    first.complete('请重试');
    await tester.pumpAndSettle();
    expect(find.text('请重试'), findsOneWidget);
    await open(tester);
    expect(fields, findsNothing);
    await tap(tester, button);
    expect(calls, [(user, password), (user, password)]);
  });

  Future<void> save(WidgetTester tester) async {
    await tester.enterText(fields.first, 'platform-A');
    await tester.enterText(fields.last, password);
    await tap(tester, remember);
    await tap(tester, button);
  }

  testWidgets('默认预填当前学号，不保存、不自动填入，密码原样传递', (tester) async {
    await open(tester, studentId: ' $user ');
    expect(tester.widget<TextField>(fields.first).controller!.text, user);
    final input = tester.widget<TextField>(fields.last);
    expect(input.obscureText, isTrue);
    expect(input.autofillHints, isNull);
    expect(input.enableSuggestions, isFalse);
    expect(input.enableIMEPersonalizedLearning, isFalse);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    await tap(tester, button);
    expect(find.text('请输入密码'), findsOneWidget);
    await tester.enterText(fields.first, '   ');
    await tester.enterText(fields.last, password);
    await tap(tester, button);
    expect(find.text('请输入平台账号'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.enterText(fields.first, ' platform-A ');
    await tap(tester, button);
    expect(calls, [('platform-A', password)]);
    expect(data, isEmpty);
    expect(find.text('湖南科技学院'), findsNothing);
  });

  testWidgets('主动勾选后按学号隔离，重开可一键填入，编辑不回显密码，删除不影响另一账号', (tester) async {
    await open(tester);
    await save(tester);
    expect(data.keys, unorderedEquals([key(user), nameKey(user)]));
    await open(tester, studentId: other);
    expect(fields, findsNWidgets(2));
    expect(tester.widget<TextField>(fields.first).controller!.text, other);
    await tester.enterText(fields.last, 'other-demo');
    await tap(tester, remember);
    await tap(tester, button);
    final otherRecord = data[key(other)]!;
    await open(tester, studentId: ' $user ');
    expect(fields, findsNothing);
    expect(find.text('platform-A'), findsOneWidget);
    expect(find.textContaining(password), findsNothing);
    expect(calls, hasLength(2));
    await tap(tester, button);
    expect(calls.last, ('platform-A', password));
    await open(tester);
    await tap(tester, find.text('编辑'));
    expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
    await tester.enterText(fields.last, 'updated-demo');
    await tap(tester, remember);
    await tap(tester, button);
    await open(tester);
    await tap(tester, button);
    expect(calls.last, ('platform-A', 'updated-demo'));
    await open(tester);
    await tap(tester, find.text('删除'));
    expect(data, {
      key(other): otherRecord,
      nameKey(other): jsonEncode({'username': other}),
    });
    expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
  });

  testWidgets('空学号只能单次手输；窄屏和大字号下表单可滚动', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(280, 470);
    addTearDown(tester.view.reset);
    data[key('')] = 'invalid';
    await open(tester, studentId: '  ', scale: 1.6);
    expect(find.text('未能读取本机账号，请重新输入'), findsNothing);
    expect(remember, findsNothing);
    await tester.enterText(fields.first, 'manual');
    await tester.enterText(fields.last, password);
    tester.view.viewInsets = const FakeViewPadding(bottom: 160);
    await tester.pumpAndSettle();
    await tap(tester, button);
    expect(calls, [('manual', password)]);
    expect(data, {key(''): 'invalid'});
  });

  testWidgets('安全存储写入失败不误报、不填入，取消保存可继续', (tester) async {
    FlutterSecureStorage.setMockInitialValues(const {});
    await open(tester);
    await save(tester);
    expect(find.text('保存失败，请重试或取消勾选'), findsOneWidget);
    expect(calls, isEmpty);
    await tap(tester, remember);
    await tap(tester, button);
    expect(calls.single, ('platform-A', password));
  });

  testWidgets('记录损坏时不传递内容，读取后被清除也不会使用旧密码', (tester) async {
    data[key(user)] = '{';
    await open(tester);
    expect(find.text('已保存在本机'), findsOneWidget);
    await tap(tester, button);
    expect(find.text('未能读取本机账号，请重新输入'), findsOneWidget);
    expect(calls, isEmpty);
    await save(tester);
    await open(tester);
    await TeachingStorageQueue.run(
      () => const FlutterSecureStorage().delete(key: key(user)),
    );
    await tap(tester, button);
    expect(find.text('本机账号已变更，请重新确认'), findsOneWidget);
    expect(calls, hasLength(1));
  });

  testWidgets('回调错误留在弹层，异常不展示原文，连续点击只调用一次', (tester) async {
    final result = Completer<String?>();
    await open(
      tester,
      fill: (name, pass) async {
        calls.add((name, pass));
        if (calls.length == 1) return result.future;
        throw StateError('synthetic-only');
      },
    );
    await tester.enterText(fields.last, password);
    await tester.tap(button);
    await tester.tap(button);
    await tester.pump();
    expect(calls, hasLength(1));
    result.complete('请先打开登录页');
    await tester.pumpAndSettle();
    expect(find.text('请先打开登录页'), findsOneWidget);
    await tap(tester, button);
    expect(find.text('未能填入，请重试'), findsOneWidget);
    expect(find.textContaining('synthetic-only'), findsNothing);
    expect(data, isEmpty);
    await tap(tester, find.byTooltip('关闭'));
    expect(find.text('湖南科技学院'), findsNothing);
  });
}
