import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/auth/vpn_setup_page.dart';
import 'package:jizhicha/jwxt_client.dart';

const _host = 'jw.huse.cn';
const _ip = '172.20.63.226';
const _dnsError = SocketException("Failed host lookup: '$_host'");

/// 保留真实 Dio 和 dart:io 的重定向处理，所有连接只会报错或落在本机。
final class _Network extends IOOverrides {
  _Network(this.route);
  final int Function(String host) route;
  final destinations = <String>[];
  final sources = <String?>[];

  @override
  Future<ConnectionTask<Socket>> socketStartConnect(
    host,
    int port, {
    sourceAddress,
    int sourcePort = 0,
  }) async {
    final address = host is InternetAddress ? host.address : host as String;
    destinations.add('$address:$port');
    sources.add((sourceAddress as InternetAddress?)?.address);
    return super.socketStartConnect(
      InternetAddress.loopbackIPv4,
      route(address),
    );
  }

  Future<T> run<T>(Future<T> Function() action) =>
      IOOverrides.runWithIOOverrides(action, this);
}

Future<HttpServer> _serve(void Function(HttpRequest) reply) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) {
    reply(request);
    request.response.close();
  });
  return server;
}

void main() {
  final client = JwxtClient();
  setUp(() => client.setVpnSourceAddress('127.0.0.1'));
  tearDown(() async {
    client.setVpnSourceAddress(null);
    await client.resetSession();
  });

  test('识别 Dio 包装的 DNS、超时、拒绝、TLS 和其他网络错误', () {
    DioException dio(DioExceptionType type, [Object? cause]) => DioException(
      requestOptions: RequestOptions(path: '/private'),
      type: type,
      error: cause,
    );
    final cases = <Object, IntranetProbeFailure>{
      dio(DioExceptionType.connectionError, _dnsError):
          IntranetProbeFailure.dns,
      dio(DioExceptionType.receiveTimeout): IntranetProbeFailure.timeout,
      TimeoutException('private'): IntranetProbeFailure.timeout,
      const SocketException('拒绝', osError: OSError('', 10061)):
          IntranetProbeFailure.refused,
      dio(DioExceptionType.badCertificate): IntranetProbeFailure.tls,
      dio(DioExceptionType.unknown, const HandshakeException()):
          IntranetProbeFailure.tls,
      const SocketException('Connection reset'): IntranetProbeFailure.network,
    };
    cases.forEach(
      (error, kind) => expect(classifyIntranetProbeError(error), kind),
    );
  });

  test('DNS 失败直连一次，保留隧道源地址、虚拟主机和登录页重定向，不带 Cookie', () async {
    final requests = <String>[];
    final server = await _serve((request) {
      requests.add('${request.headers.host} ${request.uri.path}');
      expect(request.cookies, isEmpty);
      if (request.uri.path == '/jsxsd/') {
        request.response
          ..statusCode = 302
          ..cookies.add(Cookie('session', 'probe'))
          ..headers.set(HttpHeaders.locationHeader, '/jsxsd/login');
      } else {
        request.response.write('loginToXk');
      }
    });
    final network = _Network((host) {
      if (host == _host) throw _dnsError;
      return server.port;
    });
    final result = await network.run(client.probeIntranet);
    expect(result.reachable, isTrue);
    expect(result.usedDnsFallback, isTrue);
    expect(result.failureReason, isNull);
    expect(network.destinations, ['$_host:80', '$_ip:80']);
    expect(network.sources, ['127.0.0.1', '127.0.0.1']);
    expect(requests, ['$_host /jsxsd/', '$_host /jsxsd/login']);
  });

  test('直连回退不读取或覆盖主会话 Cookie', () async {
    final cookies = <String?>[];
    final server = await _serve((request) {
      cookies.add(request.headers.value(HttpHeaders.cookieHeader));
      if (cookies.length == 1 || cookies.length == 3) {
        request.response.cookies.add(
          Cookie('sid', cookies.length == 1 ? 'main' : 'probe')..path = '/',
        );
      }
      request.response.write('ok');
    });
    final network = _Network((host) {
      if (host == _host && cookies.length == 2) throw _dnsError;
      return server.port;
    });
    await network.run(() async {
      await client.getCaptcha(); // 主会话：入口 + 图片
      expect(await client.checkIntranetReachable(), isTrue);
      await client.getCaptcha();
    });
    expect(network.destinations, contains('$_ip:80'));
    expect(cookies, [null, 'sid=main', null, 'sid=main', 'sid=main']);
  });

  test('其他域名的重定向解析失败不会触发教务 IP 回退', () async {
    final server = await _serve((request) {
      request.response
        ..statusCode = 302
        ..headers.set(HttpHeaders.locationHeader, 'http://other.invalid/');
    });
    final network = _Network((host) {
      if (host == _host) return server.port;
      throw const SocketException("Failed host lookup: 'other.invalid'");
    });
    final result = await network.run(client.probeIntranet);
    expect(result.failureReason, 'DNS 解析失败');
    expect(result.usedDnsFallback, isFalse);
    expect(network.destinations, ['$_host:80', 'other.invalid:80']);
  });

  test('轮询保留 DNS 及直连失败分类，文案不含原始异常、地址或路径', () async {
    final network = _Network((host) {
      if (host == _host) throw _dnsError;
      throw const SocketException('Connection refused: $_ip/jsxsd/?secret');
    });
    final result = await network.run(
      () => client.waitForIntranetResult(timeout: const Duration(seconds: 1)),
    );
    expect(network.destinations, ['$_host:80', '$_ip:80']);
    expect(result.reachable, isFalse);
    expect(result.failure, IntranetProbeFailure.refused);
    expect(
      intranetUnavailableMessage(result),
      '隧道已建立，但教务内网暂不可达（DNS 解析失败，直连探测：连接被拒绝），请稍后重试。',
    );
  });

  test('超时不走 IP 回退，兼容的 bool 接口仍返回 false', () async {
    final network = _Network((_) => throw const SocketException('timed out'));
    expect(await network.run(client.checkIntranetReachable), isFalse);
    final expired = await network.run(
      () => client.waitForIntranetResult(timeout: Duration.zero),
    );
    expect(intranetUnavailableMessage(expired), '隧道已建立，但教务内网暂不可达（连接超时），请稍后重试。');
    expect(network.destinations, ['$_host:80']);
  });

  test('空响应和 5xx 不回退，仍接受非空的 4xx 页面', () async {
    var status = 200;
    final server = await _serve((request) {
      request.response
        ..statusCode = status
        ..write(status == 200 ? '  ' : 'private');
    });
    final network = _Network((_) => server.port);
    final empty = await network.run(client.probeIntranet);
    expect(empty.failureReason, 'HTTP 200 空响应');
    status = 503;
    final unavailable = await network.run(client.probeIntranet);
    expect(
      intranetUnavailableMessage(unavailable),
      '隧道已建立，但教务内网暂不可达（HTTP 503 服务异常），请稍后重试。',
    );
    status = 403;
    expect(
      await network.run(
        () => client.waitForIntranet(timeout: const Duration(seconds: 1)),
      ),
      isTrue,
    );
    expect(network.destinations, List.filled(3, '$_host:80'));
  });
}
