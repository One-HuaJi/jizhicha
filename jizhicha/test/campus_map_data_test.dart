import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show Endian;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/campus_map_data.dart';
import 'package:jizhicha/campus_map_desktop.dart';
import 'package:jizhicha/campus_map_update.dart';

const _folder = 'assets/campus_map/';
const _campus = 'static-local/data/campus.geojson';
const _indoor = 'static-local/data/indoor.geojson';
const _dorms = 'static-local/data/dorms.json';
const _paths = [_campus, _indoor, _dorms];

class _BundledMap extends AssetBundle {
  final assets = <String, Uint8List>{
    for (final name in [
      ..._paths,
      'data/version.json',
      'index.html',
      'static-local/app.js',
      'static-local/data/style.json',
    ])
      '$_folder$name.gz': File('$_folder$name.gz').readAsBytesSync(),
  };
  int reads = 0;
  @override
  Future<ByteData> load(String key) async {
    reads++;
    if (key == 'AssetManifest.bin') {
      return const StandardMessageCodec().encodeMessage({
        for (final path in assets.keys)
          path: [
            {'asset': path},
          ],
      })!;
    }
    return ByteData.sublistView(assets[key]!);
  }

  Map<String, dynamic> object(String name) =>
      jsonDecode(utf8.decode(gzip.decode(assets['$_folder$name.gz']!)))
          as Map<String, dynamic>;
}

class _DesktopClient extends HttpOverrides {}

void main() {
  late Directory dir;
  late _BundledMap bundled;
  late CampusMapData store;
  late Map<String, dynamic> manifest;
  late Map<String, String> files;
  CampusMapData open() => CampusMapData(
    allowLocalPacks: true,
    bundle: bundled,
    directory: () async => dir,
  );
  Uint8List encode(Object payload) => utf8.encode(jsonEncode(payload));
  Map<String, dynamic> envelope({Map<String, String>? updates}) {
    final data = {...files, ...?updates};
    final digests = _paths
        .map(
          (k) => sha256.convert(gzip.decode(base64Decode(data[k]!))).toString(),
        )
        .join();
    final version = sha256
        .convert(utf8.encode(digests))
        .toString()
        .substring(0, 16);
    return {
      'format': 'huse-campus-data-1',
      'base': manifest['compatibility'] ?? manifest['version'],
      'version': version,
      'files': data,
    };
  }

  Uint8List changed(String path, void Function(Map<String, dynamic>) edit) {
    final raw = bundled.object(path);
    edit(raw);
    return encode(
      envelope(updates: {path: base64Encode(gzip.encode(encode(raw)))}),
    );
  }

  void replaceManifest(Map<String, dynamic> data) {
    bundled.assets['${_folder}data/version.json.gz'] = Uint8List.fromList(
      gzip.encode(encode(data)),
    );
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('jizhicha-campus-data-');
    bundled = _BundledMap();
    store = open();
    manifest = bundled.object('data/version.json');
    files = {
      for (final path in _paths)
        path: base64Encode(bundled.assets['$_folder$path.gz']!),
    };
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });

  test('常规版升级只用新内置地图，不读取、删除或覆盖预览版的旧快照', () async {
    final pack = await store.verify(
      changed(_campus, (j) => j['features'][0]['properties']['name'] = '预览版地点'),
    );
    await store.install(pack);
    final file = dir.listSync().single as File;
    final original = await file.readAsBytes();
    replaceManifest({
      ...manifest,
      'version': '1223344556677889',
      'dataVersion': '8765432112345678',
    });
    var reads = 0;
    final regular = CampusMapData(
      allowLocalPacks: false,
      bundle: bundled,
      directory: () async {
        reads++;
        return dir;
      },
    );
    expect(await regular.current(), isNull);
    expect((await regular.status()).version, '8765432112345678');
    expect((await regular.status()).custom, isFalse);
    await expectLater(regular.install(pack), throwsStateError);
    await expectLater(regular.reset(), throwsStateError);
    expect(reads, 0);
    expect(await file.readAsBytes(), orderedEquals(original));
  });

  testWidgets('内置版展示整套地图的版本，预览版保留本地文件入口', (tester) async {
    final data = CampusMapData(allowLocalPacks: false, bundle: bundled);
    await tester.pumpWidget(MaterialApp(home: CampusMapDataDialog(data: data)));
    await tester.pumpAndSettle();
    expect(find.text('地图版本 · ${manifest['version']}'), findsOneWidget);
    expect(find.text('从文件更新'), findsNothing);
    await tester.pumpWidget(
      MaterialApp(
        home: CampusMapDataDialog(key: const ValueKey(2), data: store),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('从文件更新'), findsOneWidget);
  });

  test('空目录无需加载资产，文件不可读或损坏时保留内置地图', () async {
    expect(await store.current(), isNull);
    expect(await store.current(), isNull);
    expect(bundled.reads, 0);
    expect((await store.status()).fallback, isNull);
    final absent = CampusMapData(
      allowLocalPacks: true,
      bundle: bundled,
      directory: () async => throw const FileSystemException('不可写'),
    );
    expect(await absent.current(), isNull);
    expect((await absent.status()).fallback, contains('无法读取'));
    final file = File('${dir.path}/campus_map_data_v1.json');
    await file.writeAsString('{');
    final broken = await open().status();
    expect(broken.custom, isFalse);
    expect(broken.fallback, contains('无法读取'));
    await file.writeAsBytes(Uint8List(CampusMapData.maxFileBytes + 1));
    expect((await open().status()).fallback, contains('4 MiB'));
  });

  testWidgets('数据包读取失败时管理页说明原因并显示实际使用的内置数据版本', (tester) async {
    final unavailable = CampusMapData(
      allowLocalPacks: true,
      bundle: bundled,
      directory: () async => throw const FileSystemException('不可读'),
    );
    await tester.pumpWidget(
      MaterialApp(home: CampusMapDataDialog(data: unavailable)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('已切换到内置地图'), findsOneWidget);
    expect(find.text('内置地图 · ${envelope()['version']}'), findsOneWidget);
    expect(find.text('恢复内置地图'), findsNothing);
  });

  test('首版更新包在样式和脚本更新后仍可恢复，改变兼容标识时保留原文件', () async {
    const legacy = 'a997a65d9734373e';
    final content = envelope()['version'];
    replaceManifest(
      {...manifest, 'version': legacy}
        ..remove('compatibility')
        ..remove('dataVersion'),
    );
    final old = await store.bundledVersions();
    expect(old.compatibility, legacy);
    expect(old.dataVersion, content);
    final update = changed(
      _campus,
      (j) => j['features'][0]['properties']['name'] = '西侧服务站',
    );
    final packet = (jsonDecode(utf8.decode(update)) as Map<String, dynamic>)
      ..['base'] = legacy;
    final pack = await store.verify(encode(packet));
    await store.install(pack);
    const release = '0000abcd0000abcd';
    final next = {
      ...manifest,
      'version': release,
      'compatibility': legacy,
      'dataVersion': content,
    };
    replaceManifest(next);
    final second = open();
    expect((await second.bundledVersions()).version, release);
    expect((await second.status()).version, pack.version);
    expect((await second.status()).fallback, isNull);
    expect((await second.status()).custom, isTrue);
    await expectLater(
      second.verify(encode({...packet, 'base': release})),
      throwsFormatException,
    );
    replaceManifest({...next, 'compatibility': '0123456789abcdef'});
    final third = open();
    expect(await third.current(), isNull);
    expect((await third.status()).fallback, contains('不兼容'));
    expect((await third.status()).version, content);
    await expectLater(third.install(pack), throwsFormatException);
    expect(dir.listSync(), hasLength(1));
    replaceManifest(next);
    expect((await open().current())?.version, pack.version);
    await third.reset();
    expect((await third.status()).fallback, isNull);
  });

  test('以安装包实际清单为基准，整包安装、重开、只读缓存、更新及还原', () async {
    final full = envelope();
    final pack = await store.verify(encode(full));
    expect(pack.version, full['version']);
    expect((await store.status()).version, pack.version);
    expect(pack.files.keys, orderedEquals(_paths));
    for (final k in _paths) {
      final bytes = gzip.decode(pack.files[k]!);
      expect(sha256.convert(bytes).toString(), manifest['files'][k]['sha256']);
    }
    expect(() => pack.files.clear(), throwsUnsupportedError);
    expect(() => pack.files[_campus]![0] = 0, throwsUnsupportedError);
    await store.install(pack);
    expect(await store.current(), same(pack));
    final second = open();
    final restored = await second.current();
    expect(restored?.version, pack.version);
    final before = bundled.reads;
    expect(await second.current(), same(restored));
    expect(bundled.reads, before);
    final changedMap = await store.verify(
      changed(_campus, (j) => j['features'][0]['properties']['name'] = '测试地点'),
    );
    await store.install(changedMap);
    expect(changedMap.version, isNot(pack.version));
    expect((await open().current())?.version, changedMap.version);
    expect(dir.listSync(), hasLength(1));
    replaceManifest({...manifest, 'compatibility': 'ffffffffffffffff'});
    expect(await open().current(), isNull);
    await expectLater(store.install(pack), throwsFormatException);
    await store.reset();
    expect(await store.current(), isNull);
    expect(await open().current(), isNull);
    expect(dir.listSync(), isEmpty);
  });

  test('拒绝不同基线、额外脚本或样式、缺失文件、伪造指纹和超量 gzip', () async {
    final valid = envelope();
    for (final fixture in [
      {...valid, 'format': 'unknown'},
      {...valid, 'base': 'mismatch'},
      {...valid, 'version': '0000000000000000'},
      {...valid, 'script': 'extra'},
      {
        ...valid,
        'files': {...files, 'static-local/app.js': files[_campus]},
      },
      {
        ...valid,
        'files': {...files, 'static-local/data/style.json': files[_campus]},
      },
      {
        ...valid,
        'files': {...files}..remove(_dorms),
      },
      {
        ...valid,
        'files': {...files, _campus: 'wrong'},
      },
    ]) {
      await expectLater(store.verify(encode(fixture)), throwsFormatException);
    }
    final huge = Uint8List.fromList(gzip.encode(Uint8List((4 << 20) + 1)));
    ByteData.sublistView(huge).setUint32(huge.length - 4, 1, Endian.little);
    await expectLater(
      store.verify(
        encode({
          ...valid,
          'files': {...files, _campus: base64Encode(huge)},
        }),
      ),
      throwsFormatException,
    );
    await expectLater(
      store.verify(Uint8List(CampusMapData.maxFileBytes + 1)),
      throwsFormatException,
    );
    expect(dir.listSync(), isEmpty);
  });

  test('重新签算摘要也不能注入 URL、脚本、个人字段、错误坐标或改动西座锚点', () async {
    final valid = await store.verify(encode(envelope()));
    await store.install(valid);
    final badCampus = <void Function(Map<String, dynamic>)>[
      (j) => j['features'][0]['geometry']['coordinates'] = [0, 0],
      (j) => j['features'][0]['properties']['content'] =
          'https://example.org/page',
      (j) => j['features'][0]['properties']['name'] = '<script>void 0</script>',
      (j) => j['features'][0]['properties']['telephone'] = '123',
      (j) => j['features'][0]['properties']['manager'] = 'test',
      (j) => (j['features'] as List).removeWhere((f) => f['id'] == 17236),
    ];
    for (final edit in badCampus) {
      await expectLater(
        store.verify(changed(_campus, edit)),
        throwsFormatException,
      );
    }
    await expectLater(
      store.verify(
        changed(_indoor, (j) {
          final target = (j['features'] as List).firstWhere(
            (f) => f['id'] == 6105,
          );
          target['geometry']['coordinates'][0][1][0] += 0.00001;
        }),
      ),
      throwsFormatException,
    );
    await expectLater(
      store.verify(
        changed(_dorms, (j) {
          j['floors']['桃园']['桃园7栋B区']['rooms']['1层'].remove('1101');
        }),
      ),
      throwsFormatException,
    );
    await expectLater(
      store.verify(
        changed(_dorms, (j) {
          j['floors']['松园']['松园4栋']['rooms']['3层'].add('1301');
        }),
      ),
      throwsFormatException,
    );
    expect((await open().current())?.version, valid.version);
  });

  test('Windows 回环服务按版本固定数据，不允许覆盖样式或脚本，重启恢复内置快照', () async {
    final server = CampusMapDesktop(
      bundle: bundled,
      mapData: store,
      preferredPort: 0,
    );
    final client = _DesktopClient().createHttpClient(null)
      ..findProxy = (_) => 'DIRECT';
    addTearDown(() async {
      client.close(force: true);
      await server.close();
    });
    final pack = await store.verify(
      changed(
        _campus,
        (j) => j['features'][0]['properties']['name'] = '本机校对单测',
      ),
    );
    await store.install(pack);
    final url = await server.start();
    Future<List<int>> read(Uri url) async {
      final r = await client.getUrl(url);
      final response = await r.close();
      expect(response.statusCode, 200);
      return response.fold<List<int>>([], (buf, chunk) => buf..addAll(chunk));
    }

    final campus = await read(url.resolve(_campus));
    expect(utf8.decode(campus), contains('本机校对单测'));
    for (final path in [
      'static-local/app.js',
      'static-local/data/style.json',
    ]) {
      final bytes = await read(url.resolve(path));
      expect(
        sha256.convert(bytes).toString(),
        manifest['files'][path]['sha256'],
      );
    }
    await store.reset();
    expect(
      sha256.convert(await read(url.resolve(_campus))),
      sha256.convert(campus),
    );
    await server.close();
    final original = await read((await server.start()).resolve(_campus));
    expect(
      sha256.convert(original).toString(),
      manifest['files'][_campus]['sha256'],
    );
  });
}
