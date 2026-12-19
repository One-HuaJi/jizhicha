import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:jizhicha/app_mode.dart';
import 'package:jizhicha/auth_pages.dart';
import 'package:jizhicha/campus_map_controller.dart';
import 'package:jizhicha/campus_map_page.dart';
import 'package:jizhicha/more_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const view = MethodChannel('$campusMapViewType/29');
  const permissions = MethodChannel(campusMapChannelName);
  final calls = <MethodCall>[];
  final rights = <MethodCall>[];
  late CampusMapController map;
  Future<void> emit(String method, [Object? arguments]) async {
    await messenger.handlePlatformMessage(
      view.name,
      view.codec.encodeMethodCall(MethodCall(method, arguments)),
      (response) {
        if (response != null) view.codec.decodeEnvelope(response);
      },
    );
  }

  group('校园地图原生通道', () {
    setUp(() {
      calls.clear();
      rights.clear();
      map = CampusMapController(startTimeout: const Duration(seconds: 1));
      messenger.setMockMethodCallHandler(view, (call) async {
        calls.add(call);
        return call.method == 'back' ? true : null;
      });
      messenger.setMockMethodCallHandler(permissions, (call) async {
        rights.add(call);
        return false;
      });
    });
    tearDown(() {
      map.dispose();
      messenger.setMockMethodCallHandler(view, null);
      messenger.setMockMethodCallHandler(permissions, null);
    });
    test('离线首帧才解除加载，返回按地图状态决定是否退出', () async {
      expect(campusMapViewType, 'com.one.huaji/offline_campus_map');
      expect(campusMapChannelName, 'com.one.huaji/campus_map');
      await map.attach(29);
      expect(map.phase, CampusMapPhase.loading);
      expect(await map.back(), isFalse);
      expect(calls.single.method, 'start');
      await emit('ready');
      expect(map.phase, CampusMapPhase.ready);
      expect(await map.back(), isTrue);
      expect(calls.last.method, 'back');
      expect(rights, isEmpty);
      messenger.setMockMethodCallHandler(view, (call) async => false);
      expect(await map.back(), isFalse);
    });
    test('普通打开仅在地图就绪且可见时自动申请，手动定位仍可重试', () async {
      map.dispose();
      var visible = false;
      map = CampusMapController(isVisible: () => visible);
      await map.attach(29);
      await emit('locateAuto');
      await emit('ready');
      await emit('locateAuto');
      expect(rights, isEmpty);
      expect(calls.last.method, 'locationPermission');
      expect(calls.last.arguments, isFalse);
      visible = true;
      await emit('locateAuto');
      expect(rights.single.method, 'requestLocationPermission');
      expect(calls.last.arguments, isFalse);
      await emit('locate');
      expect(rights, hasLength(2));
    });
    test('课程或目录已指定目标时，自动定位不能再弹窗或抢焦点', () async {
      messenger.setMockMethodCallHandler(view, (call) async {
        calls.add(call);
        return call.method == 'focus';
      });
      for (final fromCourse in [true, false]) {
        map.dispose();
        map = CampusMapController(hasInitialTarget: fromCourse);
        await map.attach(29);
        if (!fromCourse) map.select('place=target');
        await emit('ready');
        await emit('locateAuto');
        expect(rights, isEmpty);
        expect(calls.last.method, 'locationPermission');
        expect(calls.last.arguments, isFalse);
        await emit('locate');
        expect(rights.single.method, 'requestLocationPermission');
        rights.clear();
      }
    });
    test('用户授权期间切换到目录时，迟到的自动定位授权不回传为成功', () async {
      final pending = Completer<bool>(), requested = Completer<void>();
      var visible = true;
      map.dispose();
      map = CampusMapController(isVisible: () => visible);
      messenger.setMockMethodCallHandler(permissions, (call) {
        requested.complete();
        return pending.future;
      });
      await map.attach(29);
      await emit('ready');
      final locating = emit('locateAuto');
      await requested.future;
      visible = false;
      pending.complete(true);
      await locating;
      expect(calls.last.method, 'locationPermission');
      expect(calls.last.arguments, isFalse);
    });
    test('手动定位授权和拒绝都不影响看图', () async {
      await map.attach(29);
      await emit('locate');
      await emit('unknown');
      expect(rights, isEmpty);
      await emit('ready');
      await emit('locate');
      expect(rights.single.method, 'requestLocationPermission');
      expect(calls.last.method, 'locationPermission');
      expect(calls.last.arguments, isFalse);
      messenger.setMockMethodCallHandler(permissions, (call) async => true);
      await emit('locate');
      expect(calls.last.arguments, isTrue);
      expect(map.phase, CampusMapPhase.ready);
      messenger.setMockMethodCallHandler(permissions, null);
      await emit('locate');
      expect(calls.last.arguments, isFalse);
      expect(map.phase, CampusMapPhase.ready);
    });
    test('目录点选只保留最后目的地，就绪后复用原地图并可重选', () async {
      messenger.setMockMethodCallHandler(view, (call) async {
        calls.add(call);
        return call.method == 'focus';
      });
      map.select('place=old');
      await map.attach(29);
      map.select('place=next');
      expect(calls.map((c) => c.method), ['start']);
      await emit('ready');
      expect(calls.last.arguments, 'place=next');
      map.select('place=next');
      await Future<void>.delayed(Duration.zero);
      expect(calls.map((c) => c.method), ['start', 'focus', 'focus']);
      await map.reload();
      map.select('place=last');
      await emit('ready');
      expect(calls.last.arguments, 'place=last');
      expect(map.phase, CampusMapPhase.ready);
    });
    test('地图重载期间不把旧的定位结果发送给新页面', () async {
      final pending = Completer<bool>(), requested = Completer<void>();
      messenger.setMockMethodCallHandler(permissions, (call) {
        requested.complete();
        return pending.future;
      });
      await map.attach(29);
      await emit('ready');
      final locating = emit('locate');
      await requested.future;
      await map.reload();
      pending.complete(true);
      await locating;
      expect(calls.map((call) => call.method), ['start', 'reload']);
      await emit('failed', '地图未能打开');
      expect(map.error, '地图未能打开');
      await emit('ready');
      expect(map.phase, CampusMapPhase.failed);
      expect(await map.back(), isFalse);
      await map.reload();
      await emit('ready');
      expect(map.phase, CampusMapPhase.ready);
      expect(map.error, isNull);
    });
    test('等待返回时重载，不用旧页面迟到的未处理结果退出新地图', () async {
      final response = Completer<bool>(), sent = Completer<void>();
      messenger.setMockMethodCallHandler(view, (call) async {
        if (call.method != 'back') return null;
        sent.complete();
        return response.future;
      });
      await map.attach(29);
      await emit('ready');
      final oldBack = map.back();
      await sent.future;
      await map.reload();
      await emit('ready');
      response.complete(false);
      expect(await oldBack, isTrue);
      expect(map.phase, CampusMapPhase.ready);
    });
    test('渲染超时可重试，返回通道失效不困在地图里', () async {
      map.dispose();
      map = CampusMapController(startTimeout: const Duration(milliseconds: 20));
      await map.attach(29);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(map.phase, CampusMapPhase.failed);
      expect(map.error, contains('超时'));
      await map.reload();
      await emit('ready');
      messenger.setMockMethodCallHandler(view, null);
      expect(await map.back(), isFalse);
      expect(map.phase, CampusMapPhase.ready);
    });
  });

  test('Flutter 离线资源清单完整，用户入口无编辑、调试或网络地址', () async {
    const prefix = 'assets/campus_map/';
    final bundled = (await AssetManifest.loadFromAssetBundle(
      rootBundle,
    )).listAssets().where((s) => s.startsWith(prefix)).toSet();
    Future<List<int>> read(String relative) async {
      final data = await rootBundle.load('$prefix$relative.gz');
      return gzip.decode(Uint8List.sublistView(data));
    }

    final version =
        jsonDecode(utf8.decode(await read('data/version.json'))) as Map;
    expect(version['schema'], 1);
    final files = version['files'] as Map;
    expect(bundled, {
      '${prefix}data/version.json.gz',
      for (final key in files.keys) '$prefix$key.gz',
    });
    for (final name in files.keys.cast<String>()) {
      final bytes = await read(name);
      expect(bytes.length, files[name]['bytes'], reason: name);
      if (name.endsWith('.json') || name.endsWith('.geojson')) {
        expect(jsonDecode(utf8.decode(bytes)), isA<Map>());
      }
    }
    expect(
      files.keys,
      containsAll([
        'static-local/data/indoor.geojson',
        'static-local/data/campus.geojson',
        'static-local/data/dorms.json',
        'static-local/vendor/LICENSE.txt',
      ]),
    );
    final html = utf8.decode(await read('index.html'));
    expect(html, contains('locateMe'));
    expect(html, contains('openDorms'));
    expect(
      html,
      isNot(
        matches(
          RegExp(r'接入校园网|编辑楼栋|导出|songPanel|gis\.huse|src="https?:|file:///'),
        ),
      ),
    );
    final js = utf8.decode(await read('static-local/app.js'));
    expect(js, isNot(contains('campusMapDebug')));
    expect(js, isNot(contains('openEditor')));
  });

  group('CampusMapMessageView', () {
    testWidgets('渲染标题/说明/两个按钮，并回调各自动作', (tester) async {
      int primary = 0;
      int secondary = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CampusMapMessageView(
              icon: Icons.wifi_off,
              title: '地图加载失败',
              message: '请重新加载地图',
              primaryLabel: '重试',
              onPrimary: () => primary++,
              secondaryLabel: '用系统浏览器打开',
              onSecondary: () => secondary++,
            ),
          ),
        ),
      );

      expect(find.text('地图加载失败'), findsOneWidget);
      expect(find.text('请重新加载地图'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('用系统浏览器打开'), findsOneWidget);

      await tester.tap(find.text('重试'));
      await tester.tap(find.text('用系统浏览器打开'));
      await tester.pump();
      expect(primary, 1);
      expect(secondary, 1);
    });

    testWidgets('不传按钮文案时不渲染按钮区', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CampusMapMessageView(
              icon: Icons.map_outlined,
              title: '标题',
              message: '说明',
            ),
          ),
        ),
      );
      expect(find.byType(TextButton), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
    });
  });

  group('CampusMapPage', () {
    testWidgets(
      '桌面端显示地图入口，未点击时不启动外部浏览器',
      (tester) async {
        await tester.pumpWidget(const MaterialApp(home: CampusMapPage()));
        expect(find.text('校园地图'), findsOneWidget);
        expect(find.byTooltip('地图信息'), findsOneWidget);
        expect(find.text('打开地图'), findsOneWidget);
        expect(find.text('查看地点目录'), findsOneWidget);
        expect(find.textContaining(RegExp('离线|本地|本机')), findsNothing);
        expect(find.byType(PlatformViewLink), findsNothing);
        expect(find.textContaining('GIS'), findsNothing);
        await tester.tap(find.byTooltip('地图信息'));
        await tester.pumpAndSettle();
        const preview = bool.fromEnvironment('CAMPUS_MAP_LOCAL_PACKS');
        expect(find.text(preview ? '地图数据' : '地图信息'), findsOneWidget);
        expect(find.text('从文件更新'), preview ? findsOneWidget : findsNothing);
        expect(find.textContaining(RegExp('离线|本地|无需联网')), findsNothing);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        expect(find.text(preview ? '地图数据' : '地图信息'), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      '页面底色跟随主题（深色主题下不铺白底）',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(theme: ThemeData.dark(), home: const CampusMapPage()),
        );
        final Scaffold scaffold = tester.widget<Scaffold>(
          find.byType(Scaffold),
        );
        expect(scaffold.backgroundColor, ThemeData.dark().colorScheme.surface);
        expect(scaffold.backgroundColor, isNot(Colors.white));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  });

  testWidgets(
    '首次使用无需校园账号即可看图，返回后保留连接页',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      await tester.pumpWidget(
        const MaterialApp(
          home: VpnSetupPage(mode: AppMode.education, forceScheduleSync: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('校园地图'), findsOneWidget);
      await tester.ensureVisible(find.text('校园地图'));
      await tester.tap(find.text('校园地图'));
      await tester.pumpAndSettle();
      expect(find.byType(CampusMapPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(VpnSetupPage), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  group('MorePage', () {
    testWidgets('不再有「小组件（测试）」入口', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: MorePage()));
      expect(find.text('小组件（测试）'), findsNothing);
      expect(find.text('体测计算器'), findsOneWidget);
      expect(find.text('综测计算器'), findsOneWidget);
      expect(find.text('查找地点、楼层和门牌'), findsOneWidget);
      expect(find.text('校园地图'), findsOneWidget);
    });

    testWidgets(
      '点「校园地图」走应用内页面（不再直接跳外链）',
      (tester) async {
        await tester.pumpWidget(const MaterialApp(home: MorePage()));
        await tester.tap(find.text('校园地图'));
        await tester.pumpAndSettle();
        expect(find.byType(CampusMapPage), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  });
}
