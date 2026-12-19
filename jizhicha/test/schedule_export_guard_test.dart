import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/schedule/schedule_page.dart';

void main() {
  late Directory folder;
  late File target;
  late ScheduleExportGuard guard;
  late bool current;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('jizhicha-export-test-');
    target = File('${folder.path}${Platform.pathSeparator}sample.png');
    current = true;
    guard = ScheduleExportGuard(() => current);
  });

  tearDown(() async {
    guard.dispose();
    await for (final entry in folder.list()) {
      await entry.delete();
    }
    await folder.delete();
  });

  test('导出取消后不再写出旧任务', () async {
    guard.dispose();
    expect(await guard.write(target, (_) async => fail('不应调用写入')), isFalse);
    expect(await folder.list().toList(), isEmpty);
  });

  test('异步写入期间页面关闭，取消交付并清理临时文件', () async {
    final started = Completer<void>();
    final resume = Completer<void>();
    final save = guard.write(target, (pending) async {
      await pending.writeAsString('example');
      started.complete();
      await resume.future;
    });
    await started.future;
    guard.dispose();
    resume.complete();
    expect(await save, isFalse);
    expect(guard.active, isFalse);
    expect(await folder.list().toList(), isEmpty);
  });

  test('页面离开或换学期不覆盖之前成功导出的文件', () async {
    await target.writeAsString('previous');
    final saved = await guard.write(target, (pending) async {
      await pending.writeAsString('new');
      current = false;
    });
    expect(saved, isFalse);
    expect(await target.readAsString(), 'previous');
    expect(await folder.list().length, 1);
  });

  test('正常导出只留下目标文件，交付后切换学期不再允许分享或提示', () async {
    final saved = await guard.write(target, (f) => f.writeAsBytes([1, 2, 3]));
    expect(saved, isTrue);
    expect(await target.readAsBytes(), [1, 2, 3]);
    expect(await folder.list().length, 1);
    current = false;
    expect(guard.active, isFalse);
  });
}
