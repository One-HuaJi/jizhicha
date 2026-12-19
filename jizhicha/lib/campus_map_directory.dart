import 'dart:convert';
import 'dart:io' show gzip;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'campus_map_data.dart';

typedef DirectoryRow = ({String name, String? rooms});
typedef _Floor = ({
  String name,
  String zone,
  String block,
  String level,
  Set<String> prefixes,
  Map<String, String> numbers,
  Map<String, String> codes,
  String labels,
});

const _digits = '零一二三四五六七八九';
String _key(String value) {
  final text = value
      .toUpperCase()
      .replaceFirst(RegExp(r'[（(](?:普通教室|多媒体教室|教室|实验室|会议室|机房)[）)]$'), '')
      .replaceFirst(RegExp(r'^竹园(?=[一二三四五六七八九十1-9](?:层|楼|F))'), '竹园1栋')
      .replaceAll(RegExp(r'[\s·（）()#-]'), '')
      .replaceAllMapped(
        RegExp('[０-９]'),
        (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xfee0),
      )
      .replaceAllMapped(
        RegExp(
          r'^([桃松荷竹])园?(?:学生公寓|学生宿舍|宿舍)?([一二三四五六七八九1-9])(?:号楼|号栋|栋|舍|(?=[^\d]|$)|(?<=[一二三四五六七八九])(?=\d{3,5}$))',
        ),
        (m) => '${m[1]}园${m[2]}栋',
      )
      .replaceAll('十一层', '11层')
      .replaceAll('十一楼', '11层')
      .replaceAll('十层', '10层')
      .replaceAll('十楼', '10层')
      .replaceAllMapped(
        RegExp('[一二三四五六七八九]'),
        (m) => _digits.indexOf(m[0]!).toString(),
      )
      .replaceAllMapped(RegExp(r'第?([1-9])教学楼'), (m) => '${m[1]}教')
      .replaceAllMapped(RegExp(r'(\d+)(楼|F)'), (m) => '${m[1]}层')
      .replaceAllMapped(RegExp(r'([AB西])(?:区|座)'), (m) => m[1]!);
  return text.replaceFirstMapped(RegExp(r'(\d)(?:房间|室|号)$'), (m) => m[1]!);
}

final class CampusDirectory {
  CampusDirectory._(this._places, this._floors);
  final Map<String, Set<String>> _places;
  final List<_Floor> _floors;

  // 索引跟随资源包对象；换包后旧索引随旧快照一起释放。
  static final _indexes = Expando<Future<CampusDirectory>>();

  static Future<CampusDirectory> load({
    CampusMapData? data,
    AssetBundle? bundle,
  }) async {
    final pack = await (data ?? CampusMapData.instance).current();
    final assets = bundle ?? rootBundle;
    final Object source = pack ?? assets;
    final cached = _indexes[source];
    if (cached != null) return cached;
    final pending = _build(assets, pack);
    _indexes[source] = pending;
    try {
      return await pending;
    } catch (_) {
      if (identical(_indexes[source], pending)) _indexes[source] = null;
      rethrow;
    }
  }

  static Future<CampusDirectory> _build(
    AssetBundle bundle,
    CampusDataPack? pack,
  ) async {
    Future<Uint8List> read(String name) async {
      final key = 'static-local/data/$name';
      return pack?.files[key] ??
          Uint8List.sublistView(await bundle.load('assets/campus_map/$key.gz'));
    }

    final files = await Future.wait([
      read('campus.geojson'),
      read('dorms.json'),
    ]);
    return compute(_index, (files[0], files[1]));
  }

  static CampusDirectory _index((Uint8List, Uint8List) input) {
    Map decode(Uint8List bytes) =>
        jsonDecode(utf8.decode(gzip.decode(bytes))) as Map;
    final places = <String, Set<String>>{};
    final floors = <_Floor>[];
    final campus = decode(input.$1);
    void add(String name, [String aliases = '']) {
      if (name.isEmpty ||
          RegExp(r'\d{9,}|@|电话|联系人').hasMatch(name) ||
          const {'人行虚线', 'steps', '斑马线'}.contains(name)) {
        return;
      }
      (places[name] ??= {
        _key(name),
      }).addAll(aliases.split(RegExp('[、/，,;；|]')).map(_key));
    }

    String? gate, bamboo, canteen, track;
    for (final f in campus['features'] as List) {
      final p = f['properties'] as Map;
      final name = (p['name'] as String?)?.trim() ?? '';
      if (name.isEmpty) continue;
      if (f['id'] == 17326 || const {'新南门', '南大门', '新南校门'}.contains(name)) {
        gate = name;
        continue;
      }
      if (const {'竹园学生公寓', '竹园学生公寓1栋', '竹园宿舍'}.contains(name)) bamboo = name;
      if (const {
        '竹园运动场',
        '竹园操场',
        '竹园田径场',
        '南门操场',
        '南门运动场',
        '南区操场',
      }.contains(name)) {
        track = name;
      }
      if (name == '运动场') add(name, '操场/田径场/跑道');
      if (const {'湖南科技学院学生公寓食堂', '竹园食堂'}.contains(name)) canteen = name;
      add(name, (p['another_name'] ?? p['another_na'] ?? '') as String);
      if (f['id'] == 17279 && name == '旧图书馆') {
        add(name, '老图书馆/学生档案室/档案馆/一卡通/校园卡/补办校园卡/一卡通办理');
      }
    }
    // 只收录入口名称，旧快照中南门的门楼轮廓已失效。
    add(gate ?? '南大门', '南门/新南门/南校门/新南校门');
    add(bamboo ?? '竹园学生公寓1栋', '竹园学生公寓/竹园宿舍');
    add(canteen ?? '竹园食堂', '竹园食堂');
    add(
      track ?? '竹园运动场',
      '竹园运动场/竹园操场/竹园田径场/竹园跑道/竹园草坪/南门操场/南区操场/南区运动场/南门跑道/南门运动场/南区田径场',
    );
    final blocks = decode(input.$2)['floors'] as Map;
    for (final zone in blocks.entries) {
      for (final block in (zone.value as Map).entries) {
        final name = block.key as String;
        final title = zone.key == '南区6栋'
            ? '南区6栋'
            : zone.key == '励志楼'
            ? '励志楼 · $name'
            : name;
        final key = _key(title);
        final wing = RegExp(r'[AB]$').firstMatch(key)?[0] ?? '';
        final prefixes = {
          '',
          key,
          key.substring(0, key.length - wing.length),
          if (name == '竹园1栋') '竹园',
          if (title != name) _key(name),
        };
        final west = name == '桃园6栋B区' || name == '桃园7栋B区';
        for (final floor in (block.value['rooms'] as Map).entries) {
          final label = floor.key as String;
          final level = label.substring(0, label.length - 1);
          final numbers = <String, String>{};
          final codes = <String, String>{};
          for (final raw in (floor.value as List).cast<String>()) {
            final code = raw.replaceFirst('房间', '');
            // 桃六、桃七前三层的四个四位号属于西座，竹园 1101 仍是十一层编号。
            final isWest =
                west &&
                RegExp(r'^1[123]0[1-4]$').hasMatch(code) &&
                code[1] == level;
            final door = isWest ? '西${code.substring(1)}' : '$wing$code';
            final display = isWest ? '$door（缴费编号 $code）' : door;
            numbers[code] = numbers[door] = display;
            codes[display] = raw;
          }
          floors.add((
            name: '$title · $label',
            zone: zone.key as String,
            block: name,
            level: label,
            prefixes: prefixes,
            numbers: numbers,
            codes: codes,
            labels: numbers.values.toSet().join('　'),
          ));
        }
      }
    }
    return CampusDirectory._(places, floors);
  }

  static final _roomSuffix = RegExp(r'[A-Z]?\d{2,5}[A-Z]?$');

  String fragmentFor(DirectoryRow row, String query) {
    if (row.rooms != null) {
      final floor = _floors.firstWhere((floor) => floor.name == row.name);
      final code = floor.codes[row.rooms];
      return Uri(
        queryParameters: {
          'zone': floor.zone,
          'block': floor.block,
          'level': floor.level,
          if (code != null && row.rooms != floor.labels) 'code': code,
        },
      ).query;
    }
    final key = _key(query);
    final building = key.replaceFirst(_roomSuffix, '');
    if (key != building &&
        building.length >= 2 &&
        _places[row.name]?.contains(building) == true &&
        _key(row.name) != key &&
        !RegExp('^[桃松荷竹]园').hasMatch(building)) {
      return Uri(
        queryParameters: {
          'course': row.name + key.substring(building.length),
          'building': row.name,
        },
      ).query;
    }
    return Uri(queryParameters: {'place': row.name}).query;
  }

  List<DirectoryRow> search(String query, {bool dormsOnly = false}) {
    final key = _key(query);
    final rows = <DirectoryRow>[];
    if (!dormsOnly) {
      for (final place in _places.entries) {
        if (key.isEmpty || place.value.any((s) => s.contains(key))) {
          rows.add((name: place.key, rooms: null));
        }
      }
    }
    for (final f in _floors) {
      if (key.isEmpty || f.prefixes.any((p) => p.startsWith(key))) {
        rows.add((name: f.name, rooms: f.labels));
        continue;
      }
      for (final prefix in f.prefixes) {
        if (!key.startsWith(prefix)) continue;
        var tail = key.substring(prefix.length);
        if (tail.startsWith(f.level)) tail = tail.substring(f.level.length);
        final found = tail.isEmpty ? f.labels : f.numbers[tail];
        if (found == null) continue;
        rows.add((name: f.name, rooms: found));
        break;
      }
    }
    if (rows.isEmpty && !dormsOnly) {
      final building = key.replaceFirst(_roomSuffix, '');
      if (building.length >= 2 &&
          building != key &&
          !RegExp('^[桃松荷竹]园').hasMatch(building)) {
        for (final place in _places.entries) {
          if (place.value.contains(building)) {
            rows.add((name: place.key, rooms: null));
          }
        }
      }
    }
    return rows;
  }
}

class CampusDirectoryPage extends StatefulWidget {
  const CampusDirectoryPage({
    super.key,
    this.query = '',
    this.selectable = false,
    this.dormsOnly = false,
    this.onSearchChanged,
    this.load = CampusDirectory.load,
  });
  final Future<CampusDirectory> Function() load;
  final String query;
  final bool selectable;
  final bool dormsOnly;
  final void Function(String query, bool dormsOnly)? onSearchChanged;

  @override
  State<CampusDirectoryPage> createState() => _CampusDirectoryPageState();
}

class _CampusDirectoryPageState extends State<CampusDirectoryPage> {
  late final _search = TextEditingController(text: widget.query);
  late Future<CampusDirectory> _directory = widget.load();
  late bool _dormsOnly = widget.dormsOnly;
  bool _picked = false;

  void _change({bool? dormsOnly, bool clear = false}) {
    setState(() {
      if (clear) _search.clear();
      if (dormsOnly != null) _dormsOnly = dormsOnly;
    });
    widget.onSearchChanged?.call(_search.text, _dormsOnly);
  }

  void _select(CampusDirectory directory, DirectoryRow row) {
    if (_picked || ModalRoute.isCurrentOf(context) != true) return;
    _picked = true;
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop(directory.fragmentFor(row, _search.text));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('地点目录')),
      body: SafeArea(
        child: FutureBuilder<CampusDirectory>(
          future: _directory,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    _directory = widget.load();
                  }),
                  icon: const Icon(Icons.refresh),
                  label: const Text('重新读取目录'),
                ),
              );
            }
            final directory = snapshot.data;
            if (directory == null) {
              return const Center(child: CircularProgressIndicator.adaptive());
            }
            final rows = directory.search(_search.text, dormsOnly: _dormsOnly);
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: TextField(
                    controller: _search,
                    textInputAction: TextInputAction.search,
                    onChanged: (_) => _change(),
                    onSubmitted: (_) {
                      if (widget.selectable && rows.length == 1) {
                        _select(directory, rows.single);
                      }
                    },
                    maxLength: 128,
                    decoration: InputDecoration(
                      counterText: '',
                      hintText: '查地点、楼栋或门牌',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.clear),
                              tooltip: '清空搜索',
                              onPressed: () => _change(clear: true),
                            ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Expanded(child: Text('共 ${rows.length} 条')),
                      FilterChip(
                        selected: _dormsOnly,
                        label: const Text('只看宿舍编号'),
                        onSelected: (v) => _change(dormsOnly: v),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: rows.isEmpty
                      ? const Center(child: Text('无匹配结果，试试楼名或编号'))
                      : ListView.builder(
                          key: ValueKey((_search.text, _dormsOnly)),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: rows.length,
                          itemBuilder: (context, i) {
                            final row = rows[i];
                            return ListTile(
                              leading: Icon(
                                row.rooms == null
                                    ? Icons.place_outlined
                                    : Icons.bed_outlined,
                              ),
                              title: Text(row.name),
                              trailing: widget.selectable
                                  ? const Icon(Icons.chevron_right)
                                  : null,
                              onTap: !widget.selectable
                                  ? null
                                  : () => _select(directory, row),
                              subtitle: row.rooms == null
                                  ? null
                                  : Text(row.rooms!),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
