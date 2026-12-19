import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/campus_map_data.dart';
import 'package:jizhicha/campus_map_directory.dart';
import 'package:jizhicha/campus_map_page.dart';

class _DirectoryBundle extends AssetBundle {
  final reads = <String>[];
  bool failNext = false;

  @override
  Future<ByteData> load(String key) async {
    reads.add(key);
    if (failNext) {
      failNext = false;
      throw const FileSystemException('读取中断');
    }
    final payload = key.endsWith('campus.geojson.gz')
        ? {
            'features': [
              {
                'id': 1,
                'properties': {
                  'name': '示例办公楼',
                  'another_name': '访客服务处',
                  'content': '办公电话 12345678',
                  'manager': '测试负责人',
                  'telephone': '12345678',
                },
              },
            ],
          }
        : {'floors': {}};
    return ByteData.sublistView(
      Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(payload)))),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CampusDirectory directory;
  final bundled = CampusMapData(
    directory: () async => throw const FileSystemException(),
  );
  setUpAll(() async {
    directory = await CampusDirectory.load(data: bundled);
  });

  test('地点目录按楼栋、分区和实际楼层查号，西座保留原缴费编号', () {
    expect(directory.search('', dormsOnly: true), hasLength(149));
    for (final q in [
      '桃七西101',
      '桃园7号楼一层西座101',
      '桃七B区1101',
      '桃七一楼西１０１室',
      '桃园七舍西101',
    ]) {
      expect(directory.search(q), [
        (name: '桃园7栋B区 · 1层', rooms: '西101（缴费编号 1101）'),
      ], reason: q);
    }
    expect(directory.search('桃六西204').single.rooms, '西204（缴费编号 1204）');
    expect(directory.search('桃六三楼西204'), isEmpty);
    expect(directory.search('桃七A区1101'), isEmpty);
    expect(directory.search('松四1301').single.rooms, '1301');
    expect(directory.search('西101', dormsOnly: true), hasLength(2));
    expect(directory.search('桃七一层A101').single.rooms, 'A101');
    expect(directory.search('桃七B101').single.rooms, 'B101');
  });
  test('竹园 1101 对应十一层，竹园与桃园同号不会混在一起', () {
    for (final q in ['竹园1101', '竹园十一层1101', '竹园11层1101房间', '竹园1栋11楼1101']) {
      expect(directory.search(q), [
        (name: '竹园1栋 · 11层', rooms: '1101'),
      ], reason: q);
    }
    expect(directory.search('竹园一层101').single.rooms, '101');
    expect(directory.search('竹园一层1101'), isEmpty);
    final bamboo = directory.search('竹园', dormsOnly: true);
    expect(bamboo, hasLength(11));
    expect(bamboo.expand((r) => r.rooms!.split('　')), hasLength(320));
    expect(
      directory.search('1101').map((r) => r.name),
      containsAll(['桃园7栋B区 · 1层', '竹园1栋 · 11层']),
    );
  });
  test('地点支持简称、新南门和课表的楼栋回退', () {
    expect(directory.search('新南门').single.name, '南大门');
    expect(directory.search('南门操场').single.name, '竹园运动场');
    expect(directory.search('竹园跑道').single.name, '竹园运动场');
    expect(
      directory.search('操场').map((r) => r.name),
      containsAll(['运动场', '竹园运动场']),
    );
    expect(directory.search('一卡通').single.name, '旧图书馆');
    expect(directory.search('档案馆').single.name, '旧图书馆');
    expect(directory.search('3教').single.name, '弘毅楼');
    expect(directory.search('逸夫楼917（普通教室）').single.name, '逸夫科教楼');
    expect(directory.search('逸夫楼917（普通教室）').single.rooms, isNull);
    expect(directory.search('桃园七栋').map((r) => r.name), contains('桃园学生公寓7栋'));
    expect(
      directory.search('竹园').map((r) => r.name),
      containsAll(['竹园学生公寓1栋', '竹园食堂', '竹园运动场']),
    );
  });
  test('同一资源的并发和再次查询共用索引；切换资源或首次失败时重新读取', () async {
    final bundle = _DirectoryBundle();
    Future<CampusDirectory> open() =>
        CampusDirectory.load(data: bundled, bundle: bundle);
    final results = await Future.wait([open(), open()]);
    expect(results.last, same(results.first));
    expect(await open(), same(results.first));
    expect(bundle.reads.length, 2);
    final second = _DirectoryBundle()..failNext = true;
    await expectLater(
      CampusDirectory.load(data: bundled, bundle: second),
      throwsA(isA<FileSystemException>()),
    );
    final retry = await CampusDirectory.load(data: bundled, bundle: second);
    expect(retry, isNot(same(results.first)));
    expect(retry.search('访客服务处').single.name, '示例办公楼');
    expect(second.reads.length, 4);
  });
  test('原生目录只读底图和宿舍目录，地点只展示名称', () async {
    final bundle = _DirectoryBundle();
    final index = await CampusDirectory.load(data: bundled, bundle: bundle);
    expect(bundle.reads, [
      'assets/campus_map/static-local/data/campus.geojson.gz',
      'assets/campus_map/static-local/data/dorms.json.gz',
    ]);
    expect(index.search('访客服务处'), [(name: '示例办公楼', rooms: null)]);
    expect(index.search('测试负责人'), isEmpty);
    expect(index.search('12345678'), isEmpty);
    expect(index.search('').toString(), isNot(contains('办公电话')));
  });
  test('目录选项传递原始园区与缴费编号；地点、课程不传整段搜索历史', () {
    Map<String, String> target(String q) => Uri.splitQueryString(
      directory.fragmentFor(directory.search(q).single, q),
    );
    expect(target('桃七西101'), {
      'zone': '桃园',
      'block': '桃园7栋B区',
      'level': '1层',
      'code': '1101',
    });
    expect(target('竹园十一层1101'), {
      'zone': '竹园学生宿舍',
      'block': '竹园1栋',
      'level': '11层',
      'code': '1101房间',
    });
    expect(target('新南门'), {'place': '南大门'});
    expect(target('逸夫楼917（普通教室）'), {'course': '逸夫科教楼917', 'building': '逸夫科教楼'});
    final floors = directory.search('', dormsOnly: true);
    for (final floor in floors) {
      final args = Uri.splitQueryString(directory.fragmentFor(floor, ''));
      expect(args.keys, unorderedEquals(['zone', 'block', 'level']));
    }
  });
  testWidgets('目录条目点选返回可直接定位的目标', (tester) async {
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<String>(
                  MaterialPageRoute(
                    builder: (_) => CampusDirectoryPage(
                      load: () async => directory,
                      query: '南门操场',
                      selectable: true,
                    ),
                  ),
                );
              },
              child: const Text('打开目录'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('竹园运动场'));
    await tester.pumpAndSettle();
    expect(Uri.splitQueryString(result!), {'place': '竹园运动场'});
    expect(find.text('打开目录'), findsOneWidget);
  });
  testWidgets('搜索只在唯一匹配时直接前往，同一页再次打开保留检索条件', (tester) async {
    String? result;
    String query = '';
    bool dorms = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<String>(
                  MaterialPageRoute(
                    builder: (_) => CampusDirectoryPage(
                      load: () async => directory,
                      query: query,
                      dormsOnly: dorms,
                      selectable: true,
                      onSearchChanged: (text, only) {
                        query = text;
                        dorms = only;
                      },
                    ),
                  ),
                );
              },
              child: const Text('打开目录'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开目录'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '操场');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(find.byType(CampusDirectoryPage), findsOneWidget);
    await tester.enterText(find.byType(TextField), '南门操场');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(Uri.splitQueryString(result!), {'place': '竹园运动场'});
    await tester.tap(find.text('打开目录'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '南门操场',
    );
  });

  testWidgets('目录可搜索、清除、筛选、重试及返回', (tester) async {
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => CampusDirectoryPage(
                    query: '桃七西101',
                    load: () async {
                      if (++attempts == 1) throw const FormatException();
                      return directory;
                    },
                  ),
                ),
              ),
              child: const Text('打开目录'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新读取目录'));
    await tester.pumpAndSettle();
    expect(find.text('西101（缴费编号 1101）'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '竹园十一层1101');
    await tester.pump();
    expect(find.text('竹园1栋 · 11层'), findsOneWidget);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('只看宿舍编号'));
    await tester.pumpAndSettle();
    expect(find.text('共 149 条'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('打开目录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Android 加载中与超时后可打开原生目录，返回时保留地图页',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (call) async => null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: CampusMapPage(target: CampusMapTarget.fromCourseRoom('逸夫楼917')),
        ),
      );
      await tester.pump();
      expect(find.text('正在加载地图…'), findsOneWidget);
      for (final timeout in [false, true]) {
        if (timeout) {
          await tester.pump(const Duration(seconds: 39));
          expect(find.text('未能打开地图'), findsOneWidget);
        }
        await tester.tap(find.text('查看地点目录'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(
          tester
              .widget<CampusDirectoryPage>(find.byType(CampusDirectoryPage))
              .query,
          '逸夫楼917',
        );
        await tester.pageBack();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.byType(CampusMapPage), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
