import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/more_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.one.huaji/campus_repair');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  final calls = <MethodCall>[];
  final copied = <String>[];

  void respond(Object account, {Object? weChat}) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final result = call.method == 'openWeChat' ? weChat ?? account : account;
      if (result is Exception) throw result;
      return result;
    });
  }

  setUp(() {
    calls.clear();
    copied.clear();
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    respond(true);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<void> open(WidgetTester tester, {bool showCode = false}) async {
    await tester.pumpWidget(const MaterialApp(home: MorePage()));
    final title = find.text('报修');
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();
    expect(find.text('湘科院线上报修平台'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(showCode ? find.byTooltip('报修二维码') : title);
    await tester.pumpAndSettle();
  }

  void expectCode(WidgetTester tester) {
    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    final qr = tester.widget<Image>(
      find.descendant(of: dialog, matching: find.byType(Image)),
    );
    expect(qr.image, isNot(isA<NetworkImage>()));
    expect(tester.takeException(), isNull);
  }

  testWidgets('报修直接请求微信，不发送用户数据或额外弹窗', (tester) async {
    await open(tester);
    expect(calls.single.method, 'openAccount');
    expect(calls.single.arguments, isNull);
    expect(copied, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
  }, variant: android);

  for (final entry in <String, Object>{
    '无法跳转': false,
    '通道不可用': MissingPluginException(),
    '平台异常': PlatformException(code: 'unavailable'),
  }.entries) {
    testWidgets('报修：${entry.key}时回退打开微信，不自动复制或弹窗', (tester) async {
      respond(entry.value, weChat: true);
      await open(tester);
      expect(calls.map((call) => call.method), ['openAccount', 'openWeChat']);
      expect(calls.map((call) => call.arguments), everyElement(isNull));
      expect(copied, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
    }, variant: android);

    testWidgets('报修：服务号和微信均${entry.key}时只提示，点备用入口才展开二维码', (tester) async {
      respond(entry.value);
      await open(tester);
      expect(calls.map((call) => call.method), ['openAccount', 'openWeChat']);
      expect(calls.map((call) => call.arguments), everyElement(isNull));
      expect(copied, isEmpty);
      expect(find.text('未能打开微信'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.tap(find.text('查看二维码'));
      await tester.pumpAndSettle();
      expectCode(tester);
      expect(find.text('保存二维码'), findsOneWidget);
      expect(find.text('复制名称并打开微信'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('校园地图'), findsOneWidget);
    }, variant: android);
  }

  testWidgets('手机窄屏直接看码，不触发微信跳转', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
    await open(tester, showCode: true);
    expectCode(tester);
    expect(calls, isEmpty);
  }, variant: android);

  testWidgets('仅用户点复制后写入公开名称，微信未安装仍可看码', (tester) async {
    respond(false);
    await open(tester);
    expect(copied, isEmpty);
    await tester.tap(find.text('查看二维码'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制名称并打开微信'));
    await tester.pumpAndSettle();
    expect(copied, ['湘科院线上报修平台']);
    expect(calls.map((call) => call.method), [
      'openAccount',
      'openWeChat',
      'openWeChat',
    ]);
    expect(find.text('名称已复制，未能打开微信'), findsOneWidget);
    expectCode(tester);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  }, variant: android);

  testWidgets(
    'Windows 点击报修可扫码或复制服务号名称',
    (tester) async {
      await open(tester);
      expectCode(tester);
      expect(find.text('复制名称'), findsOneWidget);
      expect(find.text('保存二维码'), findsNothing);
      expect(calls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
