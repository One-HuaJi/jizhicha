import 'dart:ffi' show Abi;
import 'dart:io' show HandshakeException, SocketException;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jizhicha/update_check.dart';

// 更新检测的纯函数单测。
// 只测"可离线判定"的部分：版本比较、tag/重定向解析、release JSON 解析、
// 错误归类。真正发网络请求的 checkForUpdate() 不在这里测（要真网络，不稳定）。
void main() {
  group('compareVersions', () {
    test('主版本号大小', () {
      expect(compareVersions('1.1.1', '1.1.0'), greaterThan(0));
      expect(compareVersions('1.1.0', '1.1.1'), lessThan(0));
      expect(compareVersions('1.1.1', '1.1.1'), 0);
    });

    test('补零比较：1.2 与 1.2.0 视为相等', () {
      expect(compareVersions('1.2', '1.2.0'), 0);
      expect(compareVersions('1.2.0', '1.2'), 0);
    });

    test('位数不同时按缺位补 0', () {
      expect(compareVersions('1.10.0', '1.9.9'), greaterThan(0));
      expect(compareVersions('2', '1.99.99'), greaterThan(0));
    });

    test('非法数字按 0 处理，不抛异常', () {
      expect(() => compareVersions('x.y.z', '1.0.0'), returnsNormally);
      expect(compareVersions('x.y.z', '1.0.0'), lessThan(0));
    });
  });

  group('versionFromTag', () {
    test('去掉 v 前缀', () => expect(versionFromTag('v1.1.1'), '1.1.1'));
    test('大写 V 也去掉', () => expect(versionFromTag('V1.1.1'), '1.1.1'));
    test('没有前缀原样返回', () => expect(versionFromTag('1.1.1'), '1.1.1'));
    test('空白返回空串', () => expect(versionFromTag('   '), ''));
  });

  group('versionFromRedirectLocation', () {
    test('标准 releases/tag 地址', () {
      expect(
        versionFromRedirectLocation(
          'https://github.com/One-HuaJi/jizhicha/releases/tag/v1.1.1',
        ),
        '1.1.1',
      );
    });

    test('带查询串', () {
      expect(
        versionFromRedirectLocation(
          'https://github.com/One-HuaJi/jizhicha/releases/tag/v1.1.1?x=1',
        ),
        '1.1.1',
      );
    });

    test('没有 tag 段返回 null', () {
      expect(
        versionFromRedirectLocation(
          'https://github.com/One-HuaJi/jizhicha/releases',
        ),
        isNull,
      );
    });

    test('空值与非法值返回 null', () {
      expect(versionFromRedirectLocation(null), isNull);
      expect(versionFromRedirectLocation(''), isNull);
    });
  });

  group('parseLatestReleaseJson', () {
    Map<String, dynamic> release({
      String tag = 'v1.1.5',
      List<Map<String, dynamic>> assets = const [],
    }) => {
      'tag_name': tag,
      'html_url': 'https://github.com/One-HuaJi/jizhicha/releases/tag/$tag',
      'assets': assets,
    };

    Map<String, String> asset(String name, {String tag = 'v1.1.5'}) => {
      'name': name,
      'browser_download_url':
          'https://github.com/One-HuaJi/jizhicha/releases/download/$tag/$name',
    };

    const packages = {
      Abi.androidArm64: 'jizhicha-v1.1.5-arm64-v8a.apk',
      Abi.androidX64: 'jizhicha-v1.1.5-x86_64.apk',
      Abi.windowsX64: 'jizhicha-v1.1.5-windows-x64.zip',
      Abi.linuxX64: 'jizhicha-v1.1.5-Linux-x64.tar.gz',
    };
    for (final entry in packages.entries) {
      test('${entry.key} 只选本架构的安装包，忽略校验文件和其他版本', () {
        final ok = parseLatestReleaseJson(
          release(
            assets: [
              asset('${entry.value}.sha256'),
              asset(entry.value.replaceFirst('1.1.5', '1.1.4')),
              asset('jizhicha-1.1.5-Windows.zip'),
              asset('jizhicha-1.1.5-arm64.apk'),
              asset('jizhicha-Linux-x64.tar.gz'),
              ...packages.values.map(asset),
            ],
          ),
          abi: entry.key,
        );
        expect(ok!.version, '1.1.5');
        expect(ok.assetName, entry.value);
        expect(ok.downloadUrl, asset(entry.value)['browser_download_url']);
        expect(ok.hasDownload, isTrue);
        expect(ok.endpoint, 'api');
      });
    }

    test('兼容早期的 Windows ZIP 和 Android APK 文件名', () {
      const files = {
        Abi.windowsX64: 'jizhicha-1.0.9-Windows.zip',
        Abi.androidArm64: 'Jizhicha-v1.0.9-arm64.apk',
        Abi.androidX64: 'jizhicha-1.0.9-x86_64.apk',
      };
      final data = release(
        tag: 'v1.0.9',
        assets: [for (final name in files.values) asset(name, tag: 'v1.0.9')],
      );
      for (final entry in files.entries) {
        final ok = parseLatestReleaseJson(data, abi: entry.key);
        expect(ok!.assetName, entry.value);
        expect(ok.hasUpdate, isFalse);
      }
    });

    test('只发 ARM64 时其他平台不直接下载，32 位 x86 也不选 x86_64', () {
      final data = release(assets: [asset(packages[Abi.androidArm64]!)]);
      for (final abi in [Abi.androidX64, Abi.windowsX64, Abi.windowsArm64]) {
        final ok = parseLatestReleaseJson(data, abi: abi)!;
        expect(ok.hasDownload, isFalse);
        expect(ok.downloadUrl, ok.htmlUrl);
      }
      final unsupported = parseLatestReleaseJson(
        release(assets: packages.values.map(asset).toList()),
        abi: Abi.androidIA32,
      );
      expect(unsupported!.hasDownload, isFalse);
    });

    test('下载地址和发布页地址都缺失时仍可打开 Releases', () {
      final ok = parseLatestReleaseJson({
        'tag_name': 'v99.0.0',
        'html_url': '',
        'assets': [
          null,
          {'name': packages[Abi.androidX64], 'browser_download_url': '  '},
        ],
      }, abi: Abi.androidX64);
      expect(ok!.downloadUrl, releasesPageUrl);
      expect(ok.hasDownload, isFalse);
      expect(ok.statusText, contains('发布页'));
    });

    test('找不到匹配资产时回退到 html_url（不是空串）', () {
      final ok = parseLatestReleaseJson(release(), abi: Abi.androidArm64);
      expect(ok, isNotNull);
      expect(ok!.downloadUrl, contains('/releases/tag/'));
    });

    test('缺少 tag_name 返回 null', () {
      expect(
        parseLatestReleaseJson({'assets': []}, abi: Abi.androidArm64),
        isNull,
      );
    });

    test('非 Map 输入返回 null', () {
      expect(parseLatestReleaseJson('nope', abi: Abi.androidArm64), isNull);
      expect(parseLatestReleaseJson(null, abi: Abi.androidArm64), isNull);
    });

    test('hasUpdate 按当前版本判断', () {
      final newer = parseLatestReleaseJson(
        release(tag: 'v99.0.0'),
        abi: Abi.androidArm64,
      );
      final older = parseLatestReleaseJson(
        release(tag: 'v1.0.0'),
        abi: Abi.androidArm64,
      );
      expect(newer!.hasUpdate, isTrue);
      expect(older!.hasUpdate, isFalse);
    });

    test('Linux 也能识别 CI 产出的无版本号归档', () {
      for (final name in ['jizhicha-Linux-x64.tar.gz', 'Linux-x64.tar.gz']) {
        final result = parseLatestReleaseJson(
          release(assets: [asset(name)]),
          abi: Abi.linuxX64,
        );
        expect(result!.assetName, name);
        expect(result.downloadUrl, asset(name)['browser_download_url']);
      }
    });

    test('Linux 缺包、架构不符或仅有校验文件时回退到发布页', () {
      final data = release(
        tag: 'v99.0.0',
        assets: [
          asset('jizhicha-v99.0.0-Linux-x64.tar.gz.sha256'),
          asset('jizhicha-v99.0.0-Linux-arm64.tar.gz'),
          asset('jizhicha-v99.0.0-Windows-x64.zip'),
        ],
      );
      final result = parseLatestReleaseJson(data, abi: Abi.linuxX64)!;
      expect(result.hasDownload, isFalse);
      expect(result.downloadUrl, data['html_url']);
      expect(result.statusText, contains('发布页'));
      final x64 = release(assets: [asset('jizhicha-1.1.5-Linux-x64.tar.gz')]);
      expect(
        parseLatestReleaseJson(x64, abi: Abi.linuxX64)!.hasDownload,
        isTrue,
      );
      expect(
        parseLatestReleaseJson(x64, abi: Abi.linuxArm64)!.hasDownload,
        isFalse,
      );
    });

    testWidgets('更新弹窗区分 Windows、Linux 下载和无可用安装包的发布页', (tester) async {
      Future<void> open(UpdateCheckOk result) async {
        await tester.pumpWidget(const MaterialApp(home: Scaffold()));
        final context = tester.element(find.byType(Scaffold));
        final dialog = showUpdateDialog(context, result);
        await tester.pumpAndSettle();
        if (result.hasDownload) {
          expect(find.text(result.assetName!), findsOneWidget);
          expect(find.textContaining('完整解压'), findsOneWidget);
          expect(find.text('下载更新'), findsOneWidget);
        } else {
          expect(find.text('查看发布页'), findsOneWidget);
          expect(find.text('下载更新'), findsNothing);
        }
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        await dialog;
      }

      final data = release(assets: [asset(packages[Abi.windowsX64]!)]);
      await open(parseLatestReleaseJson(data, abi: Abi.windowsX64)!);
      await open(parseLatestReleaseJson(data, abi: Abi.androidX64)!);
      await open(parseLatestReleaseJson(data, abi: Abi.linuxX64)!);
      final linux = release(assets: [asset(packages[Abi.linuxX64]!)]);
      await open(parseLatestReleaseJson(linux, abi: Abi.linuxX64)!);
    });
  });

  group('classifyFailure', () {
    DioException dio(DioExceptionType type, [Object? inner]) => DioException(
      requestOptions: RequestOptions(path: '/'),
      type: type,
      error: inner,
    );

    test('超时类归为 timeout', () {
      expect(
        classifyFailure(dio(DioExceptionType.connectionTimeout)),
        UpdateCheckFailure.timeout,
      );
      expect(
        classifyFailure(dio(DioExceptionType.receiveTimeout)),
        UpdateCheckFailure.timeout,
      );
    });

    test('域名解析失败归为 dns', () {
      expect(
        classifyFailure(
          const SocketException("Failed host lookup: 'api.github.com'"),
        ),
        UpdateCheckFailure.dns,
      );
    });

    test('连不上归为 connection', () {
      expect(
        classifyFailure(const SocketException('Connection refused')),
        UpdateCheckFailure.connection,
      );
    });

    test('TLS 握手失败归为 tls', () {
      expect(
        classifyFailure(const HandshakeException('bad cert')),
        UpdateCheckFailure.tls,
      );
      expect(
        classifyFailure(dio(DioExceptionType.badCertificate)),
        UpdateCheckFailure.tls,
      );
    });

    test('connectionError 会向内层错误归类（DNS 不被吞成 unknown）', () {
      expect(
        classifyFailure(
          dio(
            DioExceptionType.connectionError,
            const SocketException("Failed host lookup: 'github.com'"),
          ),
        ),
        UpdateCheckFailure.dns,
      );
    });

    test('其它异常归为 unknown', () {
      expect(classifyFailure('weird'), UpdateCheckFailure.unknown);
    });

    test('Dio 未提供内部异常时不会递归调用自身', () {
      expect(
        classifyFailure(dio(DioExceptionType.connectionError)),
        UpdateCheckFailure.connection,
      );
      expect(
        classifyFailure(dio(DioExceptionType.unknown)),
        UpdateCheckFailure.unknown,
      );
    });

    test('无效的发布数据触发备用端点', () {
      expect(
        classifyFailure(const FormatException()),
        UpdateCheckFailure.parse,
      );
    });
  });

  group('describeUpdateCheckFailure', () {
    test('每种原因都有非空说明', () {
      for (final r in UpdateCheckFailure.values) {
        expect(describeUpdateCheckFailure(r).trim(), isNotEmpty);
      }
    });

    test('校园加速器开启时追加提示', () {
      final text = describeUpdateCheckFailure(
        UpdateCheckFailure.timeout,
        campusAcceleratorOn: true,
      );
      expect(text, contains('校园加速器'));
    });

    test('未开启时不提加速器', () {
      final text = describeUpdateCheckFailure(UpdateCheckFailure.timeout);
      expect(text.contains('校园加速器'), isFalse);
    });
  });
}
