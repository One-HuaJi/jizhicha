import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder, Endian;

import 'package:archive/archive.dart' show getCrc32;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const _folder = 'assets/campus_map/';
const _campus = 'static-local/data/campus.geojson';
const _indoor = 'static-local/data/indoor.geojson';
const _dorms = 'static-local/data/dorms.json';
const _limits = {_campus: 4 << 20, _indoor: 8 << 20, _dorms: 512 << 10};
const _format = 'huse-campus-data-1';

final class CampusDataPack {
  CampusDataPack._(this._base, this.version, Map<String, Uint8List> files)
    : files = Map.unmodifiable({
        for (final item in files.entries)
          item.key: item.value.asUnmodifiableView(),
      });

  // _base 标识兼容的数据格式和校准规则，version 仅取决于三份地图数据。
  final String _base;
  final String version;
  final Map<String, Uint8List> files;
}

typedef CampusMapVersions = ({
  String version,
  String compatibility,
  String dataVersion,
});
typedef _Installed = ({CampusDataPack? pack, String? fallback});

final class CampusMapData {
  CampusMapData({
    AssetBundle? bundle,
    Future<Directory> Function()? directory,
    this.allowLocalPacks = const bool.fromEnvironment('CAMPUS_MAP_LOCAL_PACKS'),
  }) : _bundle = bundle ?? rootBundle,
       _directory = directory ?? getApplicationSupportDirectory;

  static final instance = CampusMapData();
  static const maxFileBytes = 4 << 20;

  // 常规构建只读安装包；即使从预览版覆盖安装，也不要让旧快照优先于新地图。
  final bool allowLocalPacks;
  final AssetBundle _bundle;
  final Future<Directory> Function() _directory;
  Future<_Installed>? _cached;
  Future<void> _writes = Future.value();

  Future<File> _target() async {
    final root = await _directory();
    return File('${root.path}/campus_map_data_v1.json');
  }

  Future<CampusDataPack?> current() async => (await _installed()).pack;

  Future<_Installed> _installed() => _cached ??= _restore();

  Future<({String version, String? fallback, bool custom})> status() async {
    final state = await _installed();
    return (
      version: state.pack?.version ?? (await bundledVersions()).dataVersion,
      fallback: state.fallback,
      custom: state.pack != null,
    );
  }

  Future<_Installed> _restore() async {
    if (!allowLocalPacks) return (pack: null, fallback: null);
    try {
      final file = await _target();
      if (!await file.exists()) return (pack: null, fallback: null);
      if (await file.length() > maxFileBytes) {
        return (pack: null, fallback: '数据包超过 4 MiB。');
      }
      return (pack: await verify(await file.readAsBytes()), fallback: null);
    } on FormatException catch (error) {
      return (pack: null, fallback: error.message);
    } catch (_) {
      return (pack: null, fallback: '无法读取数据包。');
    }
  }

  Future<Uint8List> _asset(String name) async =>
      Uint8List.sublistView(await _bundle.load('$_folder$name.gz'));

  Future<CampusMapVersions> bundledVersions() async {
    final raw = gzip.decode(await _asset('data/version.json'));
    final manifest = _object(raw);
    final version = manifest['version'] as String;
    // 首版清单的资源版本同时用作兼容标识，三份文件的摘要可还原当时的数据版本。
    final compatibility = manifest.containsKey('compatibility')
        ? manifest['compatibility'] as String
        : version;
    final dataVersion = manifest.containsKey('dataVersion')
        ? manifest['dataVersion'] as String
        : _dataVersion(
            _limits.keys
                .map((k) => manifest['files'][k]['sha256'] as String)
                .join(),
          );
    final valid = RegExp(r'^[0-9a-f]{16}$');
    _require(
      manifest['schema'] == 1 &&
          [version, compatibility, dataVersion].every(valid.hasMatch),
      '内置地图版本无效。',
    );
    return (
      version: version,
      compatibility: compatibility,
      dataVersion: dataVersion,
    );
  }

  Future<CampusDataPack> verify(Uint8List file) async {
    if (file.isEmpty || file.length > maxFileBytes) {
      throw const FormatException('请选择不超过 4 MiB 的地图数据包。');
    }
    return compute(_verify, (
      file: file,
      compatibility: (await bundledVersions()).compatibility,
      campus: await _asset(_campus),
      indoor: await _asset(_indoor),
    ));
  }

  Future<void> _change(Future<void> Function() change) {
    final operation = _writes.then((_) => change());
    _writes = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> install(CampusDataPack pack) => _change(() async {
    if (!allowLocalPacks) throw StateError('当前构建使用内置地图。');
    _require(
      pack._base == (await bundledVersions()).compatibility,
      '数据包与当前地图版本不兼容。',
    );
    final bytes = await compute(_encode, pack);
    _require(bytes.length <= maxFileBytes, '数据包过大。');
    final target = await _target();
    await target.parent.create(recursive: true);
    final pending = File(
      '${target.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await pending.writeAsBytes(bytes, flush: true);
      await pending.rename(target.path);
      _cached = Future.value((pack: pack, fallback: null));
    } finally {
      try {
        if (await pending.exists()) await pending.delete();
      } on FileSystemException catch (_) {}
    }
  });

  Future<void> reset() => _change(() async {
    if (!allowLocalPacks) throw StateError('当前构建使用内置地图。');
    final file = await _target();
    if (await file.exists()) await file.delete();
    _cached = Future.value((pack: null, fallback: null));
  });
}

Uint8List _encode(CampusDataPack pack) => utf8.encode(
  jsonEncode({
    'format': _format,
    'base': pack._base,
    'version': pack.version,
    'files': {for (final e in pack.files.entries) e.key: base64Encode(e.value)},
  }),
);

void _require(bool condition, String reason) {
  if (!condition) throw FormatException(reason);
}

typedef _Input = ({
  Uint8List file,
  String compatibility,
  Uint8List campus,
  Uint8List indoor,
});
typedef _Object = Map<String, dynamic>;

String _dataVersion(String hashes) =>
    sha256.convert(utf8.encode(hashes)).toString().substring(0, 16);

CampusDataPack _verify(_Input input) {
  try {
    final envelope = _object(input.file);
    _require(
      _exact(envelope, const ['format', 'base', 'version', 'files']) &&
          envelope['format'] == _format,
      '数据包格式不正确。',
    );
    _require(envelope['base'] == input.compatibility, '数据包与当前内置地图版本不兼容。');
    final contents = envelope['files'] as _Object;
    _require(_exact(contents, _limits.keys), '只允许校园底图、室内平面和宿舍目录三份完整数据。');
    final files = <String, Uint8List>{};
    final hashes = StringBuffer();
    // 摘要顺序与 data-pack.cjs 一致，依次为校园底图、室内平面、宿舍目录。
    for (final entry in _limits.entries) {
      final key = entry.key;
      final packed = base64Decode(contents[key] as String);
      final plain = _inflate(packed, entry.value);
      hashes.write(sha256.convert(plain));
      final data = _object(plain);
      if (key == _dorms) {
        _catalog(data);
      } else {
        final baseline = key == _campus ? input.campus : input.indoor;
        _geometry(data, _object(gzip.decode(baseline)), key == _indoor);
      }
      files[key] = Uint8List.fromList(gzip.encode(plain));
    }
    final version = _dataVersion(hashes.toString());
    _require(version == envelope['version'], '数据内容与版本校验值不一致。');
    return CampusDataPack._(input.compatibility, version, files);
  } on FormatException catch (e) {
    if (e.source == null && e.message.endsWith('。')) rethrow;
    throw const FormatException('无法读取地图数据包，请检查文件格式。');
  } catch (_) {
    throw const FormatException('地图数据缺失、损坏或结构不正确。');
  }
}

bool _exact(_Object object, Iterable<String> keys) =>
    object.length == keys.length && keys.every(object.containsKey);

final class _LimitedSink extends ByteConversionSink {
  _LimitedSink(this.limit);
  final int limit;
  final bytes = BytesBuilder();
  @override
  void add(List<int> chunk) {
    _require(bytes.length + chunk.length <= limit, '地图数据解压后超过大小上限。');
    bytes.add(chunk);
  }

  @override
  void close() {}
}

Uint8List _inflate(Uint8List packed, int limit) {
  _require(
    packed.length >= 18 &&
        packed[0] == 0x1f &&
        packed[1] == 0x8b &&
        packed[2] == 8,
    '地图数据必须使用 gzip 压缩。',
  );
  final trailer = ByteData.sublistView(packed, packed.length - 8);
  final expected = trailer.getUint32(4, Endian.little);
  _require(expected > 0 && expected <= limit, '地图数据解压后超过大小上限。');
  // gzip 尾部声明的长度可能失真，解压时还要逐块限制实际输出量。
  final sink = _LimitedSink(limit);
  gzip.decoder.startChunkedConversion(sink)
    ..add(packed)
    ..close();
  final bytes = sink.bytes.takeBytes();
  _require(
    bytes.length == expected &&
        getCrc32(bytes) == trailer.getUint32(0, Endian.little),
    '压缩数据不完整或已损坏。',
  );
  return bytes;
}

_Object _object(List<int> bytes) {
  final text = utf8.decode(bytes);
  var depth = 0, containers = 0, separators = 0;
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (quoted && c == 92) {
      i++;
    } else if (c == 34) {
      quoted = !quoted;
    } else if (!quoted) {
      if (c == 91 || c == 123) {
        _require(++depth <= 14, '地图数据嵌套过深。');
        _require(++containers <= 260000, '地图对象数量异常。');
      } else if (c == 44) {
        _require(++separators <= 650000, '地图字段数量异常。');
      } else if (c == 93 || c == 125) {
        depth--;
      }
    }
  }
  return jsonDecode(text) as _Object;
}

final _unsafeText = RegExp(
  r'[\x00-\x08\x0b\x0c\x0e-\x1f<>]|//|\\\\|[a-z][\w+.-]*\s*:|www\.|\b[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}\b|\b(?:eval|alert|fetch|import|url)\s*\(',
  caseSensitive: false,
);
bool _safeText(Object? value, [int limit = 256]) =>
    value is String && value.length <= limit && !_unsafeText.hasMatch(value);

const _attributes = {
  'id',
  '0',
  '3',
  '4',
  'entrance',
  'poi',
  'name',
  'newid',
  'content',
  'natural',
  'tree_catagory',
  'building',
  'buildname',
  'height',
  'highway',
  'polygon_category',
  'layer',
  'car',
  'oneway',
  'role',
  'amenity',
  'parking:type',
  'sport_category',
  'boundary',
  'room_category',
  'en_name',
  'another_name',
  'another_na',
  'building:levels',
  'building:min_level',
  'building:default_level',
  'base_height',
  'building_part',
  '楼层数',
  'tourism',
  'icon',
  'level',
  'door_sn',
};
// 桃六、桃七西座按原楼廓和每层两个旧房间分间，换底图时须核对这些图形。
const _westBuildings = {17236, 17237};
const _westRooms = {
  6105,
  7767,
  6985,
  7177,
  5705,
  7917,
  6376,
  8893,
  8445,
  7451,
  8866,
  5290,
};

void _geometry(_Object data, _Object bundled, bool indoor) {
  _require(
    _exact(data, const ['type', 'features']) &&
        data['type'] == 'FeatureCollection',
    '需要 GeoJSON 要素集合。',
  );
  final rows = data['features'] as List;
  _require(
    rows.isNotEmpty && rows.length <= (indoor ? 20000 : 6000),
    '地图要素数量异常。',
  );
  final anchorIds = indoor ? _westRooms : _westBuildings;
  final expected = <int, _Object>{
    for (final f in (bundled['features'] as List).cast<_Object>())
      if (anchorIds.contains(f['id'])) f['id'] as int: f,
  };
  final matched = <int>{};
  var coordinates = 0, roadSegments = 0, buildings = 0;
  final floorNumber = RegExp(r'^-?\d{1,3}$');
  void point(Object? coord) {
    _require(
      coord is List &&
          coord.length == 2 &&
          coord[0] is num &&
          coord[1] is num &&
          coord[0] >= 111.55 &&
          coord[0] <= 111.65 &&
          coord[1] >= 26.16 &&
          coord[1] <= 26.26,
      '坐标应为湖南科技学院校区附近的经纬度。',
    );
    _require(++coordinates <= 150000, '地图坐标过多。');
  }

  for (final f in rows.cast<_Object>()) {
    final id = f['id'] as int;
    final p = f['properties'] as _Object, shape = f['geometry'] as _Object;
    _require(
      _exact(f, const ['type', 'id', 'properties', 'geometry']) &&
          f['type'] == 'Feature' &&
          id > 0 &&
          id <= 9007199254740991 &&
          p['id'] == id &&
          _exact(shape, const ['type', 'coordinates']),
      '图形缺失编号或属性。',
    );
    for (final e in p.entries) {
      if (e.key == 'id') continue;
      _require(
        _attributes.contains(e.key) &&
            ((e.key == 'role' && e.value == null) ||
                _safeText(e.value, e.key == 'content' ? 4096 : 256)),
        '地图属性包含不支持的字段、链接或标记。',
      );
    }
    if (indoor) {
      _require(floorNumber.hasMatch(p['level'] as String), '室内层级无效。');
    }
    if (p.containsKey('building:levels')) {
      _require(
        !indoor &&
            ++buildings <= 150 &&
            shape['type'] == 'Polygon' &&
            floorNumber.hasMatch(p['building:levels']) &&
            floorNumber.hasMatch(p['building:min_level'] ?? '0'),
        '楼栋层数或轮廓无效。',
      );
    }
    final coords = shape['coordinates'] as List;
    switch (shape['type']) {
      case 'Point':
        point(coords);
      case 'LineString':
        _require(coords.length >= 2 && coords.length <= 4096, '线段坐标数量异常。');
        coords.forEach(point);
        if (!indoor && p.containsKey('highway')) {
          roadSegments += coords.length - 1;
          _require(roadSegments <= 3000, '步行路网过于复杂。');
        }
      case 'Polygon':
        _require(coords.isNotEmpty && coords.length <= 32, '面轮廓数量异常。');
        for (final ring in coords.cast<List>()) {
          _require(ring.length >= 4 && ring.length <= 4096, '轮廓坐标数量异常。');
          ring.forEach(point);
          final origin = ring.first;
          _require(
            origin[0] == ring.last[0] && origin[1] == ring.last[1],
            '地图轮廓未闭合。',
          );
          num area = 0;
          for (var i = 1; i < ring.length; i++) {
            final a = ring[i - 1], b = ring[i];
            area +=
                (a[0] - origin[0]) * (b[1] - origin[1]) -
                (a[1] - origin[1]) * (b[0] - origin[0]);
          }
          _require(area.abs() > 1e-18, '地图轮廓没有面积。');
        }
      default:
        throw const FormatException('不支持的地图图形类型。');
    }
    if (anchorIds.contains(id)) {
      final before = expected[id]!, props = before['properties'] as _Object;
      _require(
        matched.add(id) &&
            shape['type'] == 'Polygon' &&
            jsonEncode(coords) ==
                jsonEncode(before['geometry']['coordinates']) &&
            const [
              'name',
              'level',
              'building:levels',
              'building:min_level',
            ].every((k) => props[k] == p[k]),
        '桃六、桃七西座分间依赖的旧楼廓或房间已改变。',
      );
    }
  }
  _require(matched.length == anchorIds.length, '缺少桃六、桃七西座校准图形。');
}

void _catalog(_Object data) {
  _require(_exact(data, const ['zones', 'floors']), '宿舍目录格式无效。');
  final zones = data['zones'] as _Object, floors = data['floors'] as _Object;
  _require(
    zones.isNotEmpty && zones.length <= 64 && _exact(floors, zones.keys),
    '宿舍园区与楼层不一致。',
  );
  final floorName = RegExp(r'^[1-9]\d{0,2}层$'),
      code = RegExp(r'^\d{1,5}(?:房间)?$');
  bool name(Object? v) =>
      _safeText(v, 80) &&
      (v as String).trim().isNotEmpty &&
      !const {'__proto__', 'constructor', 'prototype'}.contains(v);
  var count = 0;
  for (final zone in zones.entries) {
    final names = (zone.value as List).cast<String>();
    final blocks = floors[zone.key] as _Object;
    _require(
      name(zone.key) &&
          names.isNotEmpty &&
          names.length <= 100 &&
          names.every(name) &&
          names.toSet().length == names.length &&
          _exact(blocks, names),
      '宿舍楼栋清单不一致。',
    );
    for (final block in blocks.values.cast<_Object>()) {
      final levels = (block['available'] as List).cast<String>(),
          rooms = block['rooms'] as _Object;
      _require(
        _exact(block, const ['available', 'rooms']) &&
            levels.isNotEmpty &&
            levels.length <= 100 &&
            levels.every(floorName.hasMatch) &&
            levels.toSet().length == levels.length &&
            _exact(rooms, levels),
        '宿舍楼层清单不一致。',
      );
      for (final list in rooms.values.cast<List>()) {
        count += list.length;
        _require(
          list.isNotEmpty &&
              list.length <= 500 &&
              count <= 30000 &&
              list.cast<String>().every(code.hasMatch) &&
              list.toSet().length == list.length,
          '宿舍编号重复或格式错误。',
        );
      }
    }
  }
  for (final no in [6, 7]) {
    for (var floor = 1; floor <= 3; floor++) {
      final codes = floors['桃园']['桃园$no栋B区']['rooms']['$floor层'] as List;
      _require(
        [1, 2, 3, 4].every((n) => codes.contains('1${floor}0$n')),
        '缺少已核实的西座编号。',
      );
    }
  }
}
