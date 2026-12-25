import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/teaching_diagnostics.dart';
import 'package:jizhicha/teaching_plan_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = FlutterSecureStorage();
  TeachingDiagnostics log([String id = 'alpha']) =>
      TeachingDiagnostics(studentId: id, enabled: true, storage: storage);
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('只允许固定事件和三位以内计数，非测试包不写日志', () async {
    final disabled = TeachingDiagnostics(studentId: 'alpha', enabled: false);
    disabled.record('opened');
    expect(await disabled.report(), isEmpty);
    final a = log()
      ..record('https://example.invalid')
      ..record('opened\n陌生内容')
      ..record('web_failed', count: 1000)
      ..record('plan_edit', quota: -1)
      ..record('read_ok', count: 19, quota: 6);
    final report = await a.report();
    expect(report.split('\n'), hasLength(2));
    expect(report, contains('[read_ok] 数量 19 名额 6'));
    final raw = jsonEncode(await storage.readAll());
    for (final invalid in [
      'example.invalid',
      'alpha',
      '陌生内容',
      'opened',
      'web_failed',
      'plan_edit',
    ]) {
      expect(raw, isNot(contains(invalid)));
    }
  });

  test('连续写入保留最新80条；重新打开可查看，清理按账号隔离', () async {
    final a = log();
    for (var i = 0; i < 85; i++) {
      a.record('read_start', count: i);
    }
    log('beta').record('web_ready');
    final records = (await log().report()).split('\n');
    expect(records, hasLength(81));
    expect(records[1], endsWith('数量 84'));
    expect(records.last, endsWith('数量 5'));
    await a.clear();
    expect(await log().report(), isEmpty);
    expect(await log('beta').report(), contains('[web_ready]'));
    final local = log('')..record('opened');
    expect(await local.report(), contains('[opened]'));
    expect(await log('').report(), isEmpty);
    expect(await storage.readAll(), hasLength(1));
  });

  test('已存储记录也按白名单过滤，拒绝损坏内容', () async {
    final a = log()..record('opened');
    await a.report();
    final key = (await storage.readAll()).keys.single;
    await storage.write(
      key: key,
      value: jsonEncode([
        [0, 'read_ok', 0, 0],
        [0, 'read_ok', 'secret', null],
        [0, 'secret', 0, 0],
        [0, 'opened', null, null, 'secret'],
        [0, 'web_failed', -1, null],
      ]),
    );
    final report = await a.report();
    expect(report.split('\n'), hasLength(2));
    expect(report, isNot(contains('secret')));
    await storage.write(key: key, value: '{');
    expect(await a.report(), isEmpty);
  });

  test('清除全部账号时等待已排队的诊断记录，防止清除后又写回', () async {
    await storage.write(key: 'unrelated', value: 'keep');
    await storage.write(
      key: 'jizhicha.teaching.login.v1.example',
      value: 'mock',
    );
    final a = log();
    for (var i = 0; i < 8; i++) {
      a.record('read_start', count: i);
      log('beta').record('closed');
    }
    expect(await TeachingPlanStore.clearAll(), isTrue);
    expect(await a.report(), isEmpty);
    expect(await log('beta').report(), isEmpty);
    expect(await storage.readAll(), {'unrelated': 'keep'});
  });

  test('名单诊断仅保留阶段和范围内计数，不接受网页自报成功或原文', () async {
    final a = log()
      ..rosterFailure({
        'error': 'row',
        'choices': 19,
        'total': 19,
        'excellent': 6,
        'row': 3,
        'fields': 1,
        'depth': 2,
        'teacher': 'PRIVATE_NAME',
      })
      ..rosterFailure({
        'error': 'ok',
        'choices': 2000,
        'depth': -5,
        'fields': 'PRIVATE_FIELD',
      });
    final report = await a.report();
    expect(report, contains('[roster_total] 数量 19 名额 6'));
    expect(report, contains('[roster_row] 数量 3'));
    expect(report, contains('[roster_fields] 数量 1'));
    expect(report, contains('[roster_depth] 数量 2'));
    expect(report, isNot(contains('PRIVATE')));
    expect(report, isNot(contains('[read_ok]')));
    expect(report, contains('[read_invalid]'));
  });

  testWidgets('点击复制时才写剪贴板，清空后禁用复制', (tester) async {
    final a = log()..record('read_header');
    final messenger = tester.binding.defaultBinaryMessenger;
    final copied = <String>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add(call.arguments['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => a.show(context),
              child: const Text('日志'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('日志'));
    await tester.pumpAndSettle();
    expect(find.text('诊断日志'), findsOneWidget);
    expect(copied, isEmpty);
    await tester.tap(find.text('复制日志'));
    await tester.pumpAndSettle();
    expect(copied.single, contains('[read_header]'));
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(find.text('暂无记录'), findsOneWidget);
    expect(await a.report(), isEmpty);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
  });
}
