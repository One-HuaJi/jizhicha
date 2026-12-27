import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/app_mode.dart';
import 'package:jizhicha/auth_pages.dart';
import 'package:jizhicha/campus_vpn.dart';
import 'package:jizhicha/more_page.dart';
import 'package:jizhicha/teaching_evaluation_page.dart';
import 'package:jizhicha/teaching_mode_sheet.dart';
import 'package:jizhicha/widget_schedule_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  testWidgets('Linux 校园网不请求凭据、加载 DLL 或调用 Android 通道', (tester) async {
    final calls = <String>[];
    for (final name in ['android_vpn', 'widget_settings']) {
      final channel = MethodChannel('com.one.huaji/$name');
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
    }
    final launcher = CampusVpnLauncher();
    expect(CampusVpnLauncher.supported, isFalse);
    await launcher.start();
    expect(await launcher.currentStatus(), isNull);
    expect(await launcher.waitForCampusNetwork(), isFalse);
    await expectLater(
      launcher.connect(username: 'demo', password: 'placeholder'),
      throwsA(isA<UnsupportedError>()),
    );
    await launcher.logout();
    CampusVpnLauncher.shutdownNow();
    await WidgetScheduleStore.writeCurrentSchedule('demo');
    await WidgetScheduleStore.clear();
    await tester.pumpWidget(
      const MaterialApp(home: VpnSetupPage(mode: AppMode.education)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('https://github.com/One-HuaJi/husevpn'), findsOneWidget);
    expect(find.text('在浏览器打开 husevpn'), findsOneWidget);
    expect(calls, isEmpty);
  }, variant: linux);

  testWidgets('Linux 评教提供浏览器自主填写，直接进入也不创建原生视图', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: MorePage()));
    expect(find.textContaining('在浏览器打开'), findsOneWidget);
    expect(find.textContaining('「我帮你填」暂仅支持 Android / Windows'), findsOneWidget);
    await tester.pumpWidget(
      const MaterialApp(
        home: TeachingEvaluationPage(mode: TeachingMode.assisted),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PlatformViewLink), findsNothing);
    expect(find.textContaining('自主填写'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: linux);

  testWidgets('Linux 报修直接展示二维码，不提供 Gal 相册入口', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: MorePage()));
    await tester.ensureVisible(find.text('报修'));
    await tester.tap(find.text('报修'));
    await tester.pumpAndSettle();
    expect(find.text('用手机微信扫一扫'), findsOneWidget);
    expect(find.text('保存二维码'), findsNothing);
    expect(find.text('复制名称'), findsOneWidget);
  }, variant: linux);
}
