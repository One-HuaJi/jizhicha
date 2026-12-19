import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/campus_vpn.dart';
import 'package:jizhicha/home_page.dart';
import 'package:jizhicha/main.dart';
import 'package:jizhicha/schedule_page.dart';

final class _NoPersonalFiles extends IOOverrides {
  final paths = <String>[];

  @override
  File createFile(String path) {
    paths.add(path);
    throw StateError('unexpected file request');
  }

  @override
  Directory createDirectory(String path) {
    paths.add(path);
    throw StateError('unexpected directory request');
  }
}

void main() {
  test('异常正文、堆栈、原生未知状态不会写入提示或日志', () {
    const marker = 'private-fixture-value';
    for (final error in [
      const FormatException(marker),
      const FileSystemException(marker, marker),
      const SocketException(marker),
      FlutterError(marker),
      ArgumentError(marker),
      marker,
    ]) {
      for (final framework in [true, false]) {
        expect(
          safeErrorEvent(error, framework: framework),
          isNot(contains(marker)),
        );
      }
    }
    expect(vpnProgressLabel(marker), '正在连接校园网…');
    expect(vpnProgressLabel('tls'), '正在建立加密连接…');
  });

  testWidgets('离线演示从启动到课表和成绩都不访问个人文件', (tester) async {
    final original = IOOverrides.current;
    final noFiles = _NoPersonalFiles();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 720);
    try {
      IOOverrides.global = noFiles;
      await tester.pumpWidget(const MyApp(demo: true));
      await tester.pumpAndSettle();
      expect(find.byType(HomePage), findsOneWidget);
      expect(
        tester.widget<SchedulePage>(find.byType(SchedulePage)).studentId,
        isEmpty,
      );
      expect(find.text('示例课表'), findsOneWidget);
      expect(find.text('高等数学'), findsWidgets);
      expect(find.text('更新课表'), findsNothing);
      await tester.tap(find.text('成绩'));
      await tester.pumpAndSettle();
      expect(find.text('示例成绩'), findsOneWidget);
      expect(find.textContaining('账号 '), findsNothing);
      expect(find.text('更新成绩'), findsNothing);
      expect(find.text('切换用户'), findsNothing);
      expect(find.text('更多'), findsNothing);
      expect(find.text('设置'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    } finally {
      IOOverrides.global = original;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
    expect(noFiles.paths, isEmpty);
  });
}
