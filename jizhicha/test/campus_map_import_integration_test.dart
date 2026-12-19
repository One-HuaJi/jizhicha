import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/campus_map_data.dart';

const _legacy = 'a997a65d9734373e';
const _indoor = 'static-local/data/indoor.geojson';

class _LegacyBundle extends AssetBundle {
  @override
  Future<ByteData> load(String key) async {
    final data = await rootBundle.load(key);
    if (key != 'assets/campus_map/data/version.json.gz') return data;
    final manifest =
        jsonDecode(utf8.decode(gzip.decode(Uint8List.sublistView(data))))
            as Map;
    manifest
      ..remove('compatibility')
      ..remove('dataVersion')
      ..['version'] = _legacy;
    return ByteData.sublistView(
      Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(manifest)))),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('内置地图与首版数据格式兼容，三份数据的摘要可从旧清单还原', () async {
    final current = await CampusMapData().bundledVersions();
    final legacy = await CampusMapData(
      bundle: _LegacyBundle(),
    ).bundledVersions();
    expect(current.compatibility, _legacy);
    expect(legacy.compatibility, current.compatibility);
    expect(current.dataVersion, legacy.dataVersion);
  });

  final publisher = Platform.environment['CAMPUS_MAP_PUBLISHER'];
  if (publisher == null || publisher.isEmpty) return;
  test('桌面整批导出经 Node 发布，Flutter 校验与安装，升级后重开仍能查看修订', () async {
    final dir = await Directory.systemTemp.createTemp('campus-map-publish-');
    addTearDown(() => dir.delete(recursive: true));
    final edits = File('${dir.path}/修订 示例.json');
    final update = File('${dir.path}/地图更新.json');
    final assets = Directory('assets/campus_map').absolute.path;
    Future<Map> run(List<String> args) async {
      final result = await Process.run(
        'node',
        [publisher, assets, ...args],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      expect(result.exitCode, 0, reason: result.stderr as String);
      return jsonDecode(result.stdout as String) as Map;
    }

    await run(['--example', edits.path]);
    final preview = await run([edits.path]);
    expect(update.existsSync(), isFalse);
    final report = await run([edits.path, '--apply', update.path]);
    expect(report['version'], preview['version']);
    expect(report['base'], _legacy);
    final bytes = await update.readAsBytes();
    CampusMapData open([AssetBundle? bundle]) => CampusMapData(
      allowLocalPacks: true,
      bundle: bundle,
      directory: () async => dir,
    );
    final first = open(_LegacyBundle());
    await first.install(await first.verify(bytes));
    final current = open();
    final pack = await current.current();
    expect(pack?.version, report['version']);
    expect((await current.verify(bytes)).version, report['version']);
    expect((await current.status()).fallback, isNull);
    final indoor = jsonDecode(utf8.decode(gzip.decode(pack!.files[_indoor]!)));
    final room = (indoor['features'] as List).singleWhere(
      (f) => f['id'] == 14222,
    );
    expect(room['properties']['name'], '审计处（306）');
    expect(room['properties']['door_sn'], '306');
    await current.reset();
    expect(await open().current(), isNull);
  });
}
