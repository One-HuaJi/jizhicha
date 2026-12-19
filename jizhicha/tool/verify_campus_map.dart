import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' show InputFileStream, ZipDirectory;
import 'package:crypto/crypto.dart';

const _manifest = 'data/version.json.gz';
const _prefix = 'assets/flutter_assets/assets/campus_map/';
const _data = [
  'static-local/data/campus.geojson',
  'static-local/data/indoor.geojson',
  'static-local/data/dorms.json',
];

String _sha(List<int> bytes) => sha256.convert(bytes).toString();
String _version(String text) => _sha(utf8.encode(text)).substring(0, 16);

void _require(bool ok, String message) {
  if (!ok) throw FormatException(message);
}

void _checkNames(String source, Set<String> actual, Set<String> expected) {
  final missing = expected.difference(actual);
  final extra = actual.difference(expected);
  _require(missing.isEmpty, '$source 缺少：$missing');
  _require(extra.isEmpty, '$source 多余：$extra');
}

void _checkApk(File apk, Map<String, File> local, Map<String, String> hashes) {
  final input = InputFileStream(apk.path);
  try {
    // 直接枚举中央目录，保留重复条目；只解压地图文件，不解包 APK。
    final zip = ZipDirectory()..read(input);
    final seen = <String>{};
    for (final header in zip.fileHeaders) {
      final name = header.filename;
      if (!name.startsWith(_prefix) || name.endsWith('/')) continue;
      final key = name.substring(_prefix.length);
      _require(seen.add(key), 'APK 地图文件重复：$key');
      _require(header.file?.filename == name, 'APK 条目名称不一致：$key');
      final file = local[key];
      if (file == null) throw FormatException('APK 多余：$key');
      _require(header.uncompressedSize == file.lengthSync(), 'APK 文件大小不符：$key');
      final bytes = header.file!.getStream().toUint8List();
      _require(_sha(bytes) == hashes[key], 'APK 内容不符：$key');
    }
    _checkNames('APK', seen, local.keys.toSet());
  } finally {
    input.closeSync();
  }
}

Map<String, Object> verifyCampusMap(Directory assets, {File? apk}) {
  final root = assets.absolute.uri;
  final local = <String, File>{};
  for (final entry in assets.absolute.listSync(
    recursive: true,
    followLinks: false,
  )) {
    if (entry is Directory) continue;
    if (entry is! File) throw FormatException('地图资源不能使用链接：${entry.path}');
    final key = entry.uri.pathSegments
        .skip(root.pathSegments.length - 1)
        .join('/');
    local[key] = entry;
  }
  final manifest = local[_manifest];
  if (manifest == null) throw const FormatException('缺少地图清单：$_manifest');
  final raw = manifest.readAsBytesSync();
  final m = jsonDecode(utf8.decode(gzip.decode(raw))) as Map<String, dynamic>;
  _require(m['schema'] == 1, '地图清单格式错误');
  final compatibility = m['compatibility'];
  _require(
    compatibility is String &&
        RegExp(r'^[0-9a-f]{16}$').hasMatch(compatibility),
    '地图兼容标识错误',
  );
  final files = m['files'] as Map<String, dynamic>;
  for (final key in [
    'index.html',
    'static-local/app.js',
    'static-local/data/style.json',
    ..._data,
  ]) {
    _require(files.containsKey(key), '清单缺少必要资源：$key');
  }
  final keys = files.keys.toList()..sort();
  _checkNames('工程', local.keys.toSet(), {
    _manifest,
    for (final key in keys) '$key.gz',
  });
  final hashes = {_manifest: _sha(raw)};
  final plainHashes = <String, String>{};
  var total = raw.length;
  for (final key in keys) {
    final meta = files[key] as Map<String, dynamic>;
    final path = '$key.gz';
    final packed = local[path]!.readAsBytesSync();
    total += packed.length;
    final digest = hashes[path] = _sha(packed);
    _require(
      meta['gzipBytes'] == packed.length && meta['gzipSha256'] == digest,
      '压缩内容与清单不符：$path',
    );
    final plain = gzip.decode(packed);
    final sha = plainHashes[key] = _sha(plain);
    _require(
      meta['bytes'] == plain.length && meta['sha256'] == sha,
      '解压内容与清单不符：$key',
    );
  }
  // 与 generate.cjs、data-pack.cjs 保持一致：资源按路径排序，三份数据使用固定顺序。
  final version = _version(
    jsonEncode([
      for (final key in keys) [key, plainHashes[key]],
    ]),
  );
  final dataVersion = _version(_data.map((key) => plainHashes[key]!).join());
  _require(m['version'] == version, '资源版本与清单不符');
  _require(m['dataVersion'] == dataVersion, '数据版本与清单不符');
  if (apk != null) _checkApk(apk, local, hashes);
  return {
    'version': version,
    'dataVersion': dataVersion,
    'compatibility': compatibility as String,
    'fileCount': local.length,
    'gzipBytes': total,
    if (apk != null) 'apkFilesVerified': local.length,
  };
}

void main(List<String> args) {
  if (args.length > 1 || args.any((arg) => arg.startsWith('-'))) {
    stderr.writeln('用法：dart tool/verify_campus_map.dart [应用.apk]');
    if (args.length != 1 || args.single != '--help') exitCode = 64;
    return;
  }
  try {
    final assets = Directory.fromUri(
      Platform.script.resolve('../assets/campus_map/'),
    );
    final result = verifyCampusMap(
      assets,
      apk: args.isEmpty ? null : File(args.single),
    );
    stdout.writeln(jsonEncode(result));
  } catch (error) {
    stderr.writeln('校园地图校验失败：$error');
    exitCode = 1;
  }
}
