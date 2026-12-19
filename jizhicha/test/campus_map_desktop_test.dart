import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/campus_map_desktop.dart';
import 'package:jizhicha/campus_map_page.dart';

const root = 'assets/campus_map/';
const source = '<!doctype html><title>校园地图</title>';

class _MapAssets extends AssetBundle {
  final files = <String, List<int>>{
    '${root}index.html.gz': gzip.encode(utf8.encode(source)),
    '${root}static-local/app.js.gz': gzip.encode(utf8.encode('void 0')),
    '${root}static-local/data/campus.geojson.gz': gzip.encode(
      utf8.encode('{}'),
    ),
    '${root}static-local/glyphs/xiaomi/0-255.pbf.gz': gzip.encode([0, 255, 53]),
    '${root}data/version.json.gz': gzip.encode(utf8.encode('{"version":1}')),
    '${root}static-local/data/broken.json.gz': [1, 2, 3],
    '${root}notes.txt.gz': gzip.encode([42]),
    'assets/templates/example.js.gz': gzip.encode([43]),
  };
  final reads = <String>[];

  @override
  Future<ByteData> load(String key) async {
    reads.add(key);
    if (key == 'AssetManifest.bin') {
      return const StandardMessageCodec().encodeMessage({
        for (final path in files.keys)
          path: [
            {'asset': path},
          ],
      })!;
    }
    final bytes = files[key];
    if (bytes == null) throw StateError(key);
    return ByteData.sublistView(
      Uint8List.fromList([9, ...bytes, 7]),
      1,
      bytes.length + 1,
    );
  }
}

class _LoopbackClient extends HttpOverrides {}

typedef _Reply = ({int status, HttpHeaders headers, List<int> body});

void main() {
  late _MapAssets assets;
  late CampusMapDesktop server;
  late HttpClient client;

  setUp(() {
    assets = _MapAssets();
    server = CampusMapDesktop(bundle: assets, preferredPort: 0);
    client = _LoopbackClient().createHttpClient(null)
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 4)
      ..findProxy = (_) => 'DIRECT';
  });

  tearDown(() async {
    client.close(force: true);
    await server.close();
  });

  Future<_Reply> request(
    Uri url, {
    String method = 'GET',
    Map<String, String> headers = const {},
  }) async {
    final r = await client.openUrl(method, url);
    r.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    headers.forEach(r.headers.set);
    final response = await r.close();
    final bytes = await response.fold<List<int>>(
      [],
      (data, chunk) => data..addAll(chunk),
    );
    return (
      status: response.statusCode,
      headers: response.headers,
      body: bytes,
    );
  }

  test('桌面地图同时打开复用同一回环服务，入口和字形支持浏览器编解码', () async {
    final entries = await Future.wait([server.start(), server.start()]);
    final uri = entries.first;
    expect(uri, entries.last);
    expect(uri.host, '127.0.0.1');
    expect(uri.path, '/${root}index.html');
    expect(assets.reads, ['AssetManifest.bin']);
    final page = await request(uri);
    expect(page.status, 200);
    expect(utf8.decode(page.body), source);
    expect(page.headers.contentType?.mimeType, 'text/html');
    expect(page.headers.contentType?.charset, 'utf-8');
    expect(
      page.headers.value('content-security-policy'),
      contains("worker-src 'self' blob:"),
    );
    expect(page.headers.value('cross-origin-resource-policy'), 'same-origin');
    expect(page.headers.value('access-control-allow-origin'), isNull);

    final script = await request(
      uri.resolve('static-local/app.js'),
      headers: {
        'origin': uri.origin,
        'sec-fetch-site': 'same-origin',
        'referer': uri.toString(),
      },
    );
    expect(script.status, 200);
    expect(script.headers.contentType?.mimeType, 'text/javascript');
    final version = await request(uri.resolve('data/version.json'));
    expect(jsonDecode(utf8.decode(version.body)), {'version': 1});
    final glyph = uri.resolve('static-local/glyphs/xiaomi/0-255.pbf');
    final packed = await request(
      glyph,
      headers: {'accept-encoding': 'br, gzip'},
    );
    expect(packed.headers.contentType?.mimeType, 'application/x-protobuf');
    expect(packed.headers.value('content-encoding'), 'gzip');
    expect(
      packed.body,
      assets.files['${root}static-local/glyphs/xiaomi/0-255.pbf.gz'],
    );
    final plain = await request(
      glyph,
      headers: {'accept-encoding': '*;q=1, gzip;q=0'},
    );
    expect(plain.body, [0, 255, 53]);
    expect(plain.headers.value('content-encoding'), isNull);
    final head = await request(
      uri.resolve('static-local/data/campus.geojson'),
      method: 'HEAD',
    );
    expect(head.headers.contentType?.mimeType, 'application/geo+json');
    expect(head.body, isEmpty);
    expect(head.headers.contentLength, 2);
  });

  test('不同课程复用本机入口，地点只出现在片段中，特殊字符完整还原', () async {
    final original = await server.start();
    for (final room in ['行政楼906', '明德楼 A903（教室#1 & B+）']) {
      final target = CampusMapTarget.fromCourseRoom(room)!;
      final uri = await server.start(fragment: target.fragment);
      expect(uri.removeFragment(), original);
      expect(uri.hasQuery, isFalse);
      expect(Uri.splitQueryString(uri.fragment), {
        'course': room,
        'building': room.startsWith('行政') ? '行政楼' : '明德楼',
      });
      expect((await request(uri)).status, 200);
    }
    expect((await server.start()).hasFragment, isFalse);
  });

  test('桌面地图拒绝跨站读取、非白名单路径、错误主机和写请求', () async {
    final uri = await server.start();
    final before = assets.reads.length;
    for (final header in [
      {'host': 'localhost:${uri.port}'},
      {'origin': 'https://example.org'},
      {'origin': 'null'},
      {'sec-fetch-site': 'cross-site'},
      {'sec-fetch-site': 'same-site'},
      {'referer': 'https://example.org/'},
    ]) {
      final blocked = await request(uri, headers: header);
      expect(blocked.status, 403, reason: '$header');
      expect(blocked.body, isEmpty);
    }
    for (final path in [
      '/',
      '/assets/templates/example.js',
      'notes.txt',
      'static-local/app.js.gz',
      'static-local/data/unknown.json',
      'static-local/%2fapp.js',
      'test.dart',
    ]) {
      expect((await request(uri.resolve(path))).status, 404, reason: path);
    }
    expect((await request(uri, method: 'POST')).status, 405);
    expect(assets.reads.length, before);
    final damaged = await request(uri.resolve('static-local/data/broken.json'));
    expect(damaged.status, 500);
    expect(damaged.body, isEmpty);
    expect((await request(uri)).status, 200);
  });

  test('桌面地图固定端口冲突时切换端口，服务关闭不会影响已占用的端口', () async {
    final primary = await server.start();
    final sibling = CampusMapDesktop(
      bundle: assets,
      preferredPort: primary.port,
    );
    addTearDown(sibling.close);
    final secondary = await sibling.start();
    expect(primary.port, isNot(secondary.port));
    expect((await request(secondary)).status, 200);
    await sibling.close();
    expect((await request(primary)).status, 200);
    await server.close();
    final resumed = await server.start();
    expect((await request(resumed)).status, 200);
  });

  test('桌面地图资源缺失启动失败，补齐后可重试', () async {
    final index = assets.files.remove('${root}index.html.gz')!;
    await expectLater(server.start(), throwsStateError);
    assets.files['${root}index.html.gz'] = index;
    expect((await request(await server.start())).status, 200);
  });
}
