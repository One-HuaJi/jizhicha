import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' show Archive, ArchiveFile, ZipEncoder;
import 'package:flutter_test/flutter_test.dart';

import '../tool/verify_campus_map.dart' show verifyCampusMap;

void main() {
  const prefix = 'assets/flutter_assets/assets/campus_map/';
  const manifest = 'data/version.json.gz';
  final source = Directory('assets/campus_map').absolute;
  late Directory temp;
  late Directory assets;
  late Map<String, File> files;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('campus-map-check-');
    assets = Directory.fromUri(temp.uri.resolve('地图/'))..createSync();
    files = {};
    for (final file in source.listSync(recursive: true).whereType<File>()) {
      final key = file.path
          .substring(source.path.length + 1)
          .replaceAll(Platform.pathSeparator, '/');
      final target = File.fromUri(assets.uri.resolve(key));
      target.parent.createSync(recursive: true);
      files[key] = file.copySync(target.path);
    }
  });
  tearDown(() => temp.deleteSync(recursive: true));

  test('清单匹配真实地图；缺失或多余的资源、等长字节篡改均失败', () {
    expect(verifyCampusMap(assets)['fileCount'], files.length);
    final stale = File.fromUri(assets.uri.resolve('outdated.gz'))..createSync();
    expect(() => verifyCampusMap(assets), throwsFormatException);
    stale.deleteSync();
    final item = files['index.html.gz']!;
    final data = item.readAsBytesSync();
    data[0] ^= 1;
    item.writeAsBytesSync(data);
    expect(() => verifyCampusMap(assets), throwsFormatException);
    item.deleteSync();
    expect(() => verifyCampusMap(assets), throwsFormatException);
  });

  test('用实际内容重算资源与数据版本，并核对压缩前的摘要', () {
    final file = files[manifest]!;
    final raw = utf8.decode(gzip.decode(file.readAsBytesSync()));
    for (final field in ['version', 'dataVersion', 'sha256']) {
      final m = jsonDecode(raw) as Map;
      final entry = field == 'sha256' ? m['files']['index.html'] as Map : m;
      final value = entry[field] as String;
      entry[field] = (value.startsWith('0') ? '1' : '0') + value.substring(1);
      file.writeAsBytesSync(gzip.encode(utf8.encode(jsonEncode(m))));
      expect(
        () => verifyCampusMap(assets),
        throwsFormatException,
        reason: field,
      );
    }
  });

  test('逐个比较 APK 内的 gzip 和清单，忽略非地图内容', () {
    final apk = File.fromUri(temp.uri.resolve('sample.apk'));
    void build({
      bool missing = false,
      bool altered = false,
      bool extra = false,
    }) {
      final zip = Archive()..add(ArchiveFile.bytes('classes.dex', [1]));
      for (final entry in files.entries) {
        final bytes = entry.value.readAsBytesSync();
        if (entry.key == manifest) {
          if (missing) continue;
          if (altered) bytes[0] ^= 1;
        }
        zip.add(ArchiveFile.bytes('$prefix${entry.key}', bytes));
      }
      if (extra) zip.add(ArchiveFile.bytes('${prefix}stale.gz', [1]));
      apk.writeAsBytesSync(ZipEncoder().encode(zip));
    }

    build();
    expect(verifyCampusMap(assets, apk: apk)['apkFilesVerified'], files.length);
    build(missing: true);
    expect(() => verifyCampusMap(assets, apk: apk), throwsFormatException);
    build(altered: true);
    expect(() => verifyCampusMap(assets, apk: apk), throwsFormatException);
    build(extra: true);
    expect(() => verifyCampusMap(assets, apk: apk), throwsFormatException);
  });
}
