import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'campus_map_data.dart';

final class CampusMapDesktop {
  CampusMapDesktop({
    AssetBundle? bundle,
    this.preferredPort = 38721,
    this.mapData,
  }) : _bundle = bundle ?? rootBundle;

  static final instance = CampusMapDesktop(mapData: CampusMapData.instance);
  static const _root = 'assets/campus_map/';
  static const _entry = '/${_root}index.html';
  static const _types = {
    'html': 'text/html; charset=utf-8',
    'js': 'text/javascript; charset=utf-8',
    'css': 'text/css; charset=utf-8',
    'json': 'application/json; charset=utf-8',
    'geojson': 'application/geo+json; charset=utf-8',
    'pbf': 'application/x-protobuf',
    'txt': 'text/plain; charset=utf-8',
  };
  static const _policy =
      "default-src 'none'; script-src 'self'; "
      "style-src 'self' 'unsafe-inline'; worker-src 'self' blob:; "
      "font-src 'self' data:; img-src 'self' blob: data:; "
      "connect-src 'self' blob: data:; base-uri 'none'; "
      "form-action 'none'; frame-ancestors 'none'";

  final AssetBundle _bundle;
  final CampusMapData? mapData;
  final int preferredPort;
  Future<HttpServer>? _running;

  Future<Uri> start({String? fragment}) async {
    final pending = _running ??= _bind();
    try {
      final server = await pending;
      if (!identical(_running, pending)) {
        throw StateError('校园地图已关闭');
      }
      final entry = Uri.http('127.0.0.1:${server.port}', _entry);
      return fragment == null ? entry : entry.replace(fragment: fragment);
    } catch (_) {
      if (identical(_running, pending)) _running = null;
      rethrow;
    }
  }

  Future<void> close() async {
    final pending = _running;
    _running = null;
    if (pending != null) {
      final server = await pending;
      await server.close(force: true);
    }
  }

  Future<HttpServer> _bind() async {
    final manifest = await AssetManifest.loadFromAssetBundle(_bundle);
    final assets = <String, String>{};
    for (final key in manifest.listAssets()) {
      if (!key.startsWith(_root) || !key.endsWith('.gz')) continue;
      final path = key.substring(_root.length, key.length - 3);
      if (path != 'index.html' &&
          path != 'data/version.json' &&
          !path.startsWith('static-local/')) {
        continue;
      }
      if (path.split('/').any((s) => s.isEmpty || s == '.' || s == '..')) {
        continue;
      }
      if (!_types.containsKey(path.split('.').last)) continue;
      assets['/$_root$path'] = key;
    }
    if (!assets.containsKey(_entry)) {
      throw StateError('缺少校园地图资源');
    }

    // 每次启动固定一份数据，避免分次加载底图和楼层时混入另一个版本。
    final overrides = (await mapData?.current())?.files;
    HttpServer server;
    try {
      // 收藏和历史按来源存储，优先复用固定端口以便下次打开时读取。
      server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        preferredPort,
      );
    } on SocketException {
      if (preferredPort == 0) rethrow;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    }
    final host = '127.0.0.1:${server.port}';
    server.idleTimeout = const Duration(seconds: 15);
    server.listen(
      (request) => unawaited(_reply(request, host, assets, overrides)),
      onError: (Object _) {},
    );
    return server;
  }

  static bool _local(HttpRequest request, String host) {
    final headers = request.headers;
    final origin = 'http://$host';
    final site = headers['sec-fetch-site']?.join(',');
    final referrer = headers[HttpHeaders.refererHeader]?.join(',');
    return headers[HttpHeaders.hostHeader]?.join(',') == host &&
        (!request.uri.hasAuthority || request.uri.authority == host) &&
        (headers['origin']?.join(',') ?? origin) == origin &&
        (site == null || site == 'none' || site == 'same-origin') &&
        (referrer == null || referrer.startsWith('$origin/'));
  }

  static bool _acceptsGzip(HttpHeaders headers) {
    var wildcard = false;
    final encodings =
        headers[HttpHeaders.acceptEncodingHeader]?.join(',') ?? '';
    for (final item in encodings.toLowerCase().split(',')) {
      final parts = item.trim().split(';');
      final encoding = parts.first.trim();
      if (encoding != 'gzip' && encoding != '*') continue;
      final allowed = parts.skip(1).every((parameter) {
        final pair = parameter.split('=');
        return pair.length == 2 &&
            pair.first.trim() == 'q' &&
            (double.tryParse(pair.last.trim()) ?? 0) > 0;
      });
      if (encoding == 'gzip') return allowed;
      wildcard = allowed;
    }
    return wildcard;
  }

  Future<void> _reply(
    HttpRequest request,
    String host,
    Map<String, String> assets,
    Map<String, Uint8List>? overrides,
  ) async {
    final response = request.response;
    try {
      final headers = response.headers;
      headers
        ..set('Content-Security-Policy', _policy)
        ..set('Cross-Origin-Resource-Policy', 'same-origin')
        ..set('Referrer-Policy', 'no-referrer')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set(HttpHeaders.cacheControlHeader, 'no-store');
      if (!_local(request, host)) {
        response.statusCode = HttpStatus.forbidden;
        return;
      }
      final head = request.method == 'HEAD';
      if (!head && request.method != 'GET') {
        response.statusCode = HttpStatus.methodNotAllowed;
        headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
        response.persistentConnection = false;
        return;
      }
      if (request.contentLength > 0 ||
          request.headers[HttpHeaders.transferEncodingHeader] != null) {
        response.statusCode = HttpStatus.badRequest;
        response.persistentConnection = false;
        return;
      }
      final path = request.uri.path;
      final key = assets[path];
      if (key == null) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final relative = key.substring(_root.length, key.length - 3);
      final packed =
          overrides?[relative] ??
          Uint8List.sublistView(await _bundle.load(key));
      final encoded = _acceptsGzip(request.headers);
      final bytes = encoded ? packed : gzip.decode(packed);
      headers.contentType = ContentType.parse(_types[path.split('.').last]!);
      headers.set(HttpHeaders.varyHeader, 'Accept-Encoding');
      if (encoded) headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
      response.contentLength = bytes.length;
      if (!head) response.add(bytes);
    } catch (_) {
      response.statusCode = HttpStatus.internalServerError;
    } finally {
      try {
        await response.close();
      } on IOException catch (_) {}
    }
  }
}
