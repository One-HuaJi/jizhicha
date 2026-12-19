import 'dart:async' show runZonedGuarded, unawaited;
import 'dart:io' show FileSystemException, SocketException;

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app_bootstrap_page.dart';
import 'campus_environment.dart';
import 'campus_vpn.dart';
import 'home_page.dart';
import 'jwxt_client.dart';
import 'demo_mode.dart';
import 'theme.dart';

void main(List<String> args) {
  // 用 runZonedGuarded 包一层：所有未捕获的异步异常都会进 zoneError，
  // 避免被 Flutter 静默吞掉导致 UI 看起来"卡死未响应"。
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      FlutterError.onError = (details) {
        if (kDebugMode) {
          debugPrint(safeErrorEvent(details.exception, framework: true));
        }
      };
      ErrorWidget.builder = (_) => const ColoredBox(
        color: Color(0xFF342E29),
        child: Center(
          child: Text(
            '页面暂时无法显示',
            textDirection: TextDirection.ltr,
            style: TextStyle(color: Colors.white),
          ),
        ),
      );
      if (const bool.fromEnvironment('JIZHICHA_DEMO') ||
          args.contains('--demo')) {
        // 不初始化全局校园网控制器：其构造函数会恢复凭据和后台保活。
        runApp(const MyApp(demo: true));
        return;
      }
      // 注入加速器源地址回调，避免 campus_vpn.dart 反向依赖 JwxtClient。
      CampusVpnLauncher.onSourceAddressChanged = (ip) {
        JwxtClient().setVpnSourceAddress(ip);
      };
      // 给环境控制器注入真实的内网探测与会话重置实现。
      //
      // 探测使用**教务端点**而不是校内域名服务器：实测同一时刻教务端点可达、
      // 校内域名服务器可能完全不可达。用后者当在线判据会让状态机永远停在
      // tunnelUp、UI 一直显示"离线模式"。教务端点才是用户真正要用的那个。
      campusEnvironment.configure(
        probe: ({required Duration timeout}) =>
            JwxtClient().checkIntranetReachable(timeout: timeout),
        resetSession: () => JwxtClient().resetSession(),
        onTunnelEstablished: (ip) => JwxtClient().setVpnSourceAddress(ip),
      );
      // 让教务客户端能问一句"这条隧道现在还活着吗"。只依赖源地址非空，会在
      // 原生隧道悄悄死掉时继续往一个不存在的虚拟网卡发包，错误信息完全对不上
      // 用户的实际处境（见 JwxtClient.tunnelAlive 的注释）。
      JwxtClient().tunnelAlive = () => campusEnvironment.acceleratorUp;
      runApp(const MyApp());
    },
    (error, _) {
      if (kDebugMode) debugPrint(safeErrorEvent(error, framework: false));
    },
  );
}

class MyApp extends StatefulWidget {
  const MyApp({this.demo = false, super.key});

  final bool demo;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    themeNotifier.addListener(_onThemeChanged);
    if (!widget.demo) ThemeService.load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (!widget.demo) CampusVpnLauncher.shutdownNow();
    // 全局环境控制器持有 60 秒健康检查定时器，进程退出时一并停掉，
    // 避免测试或热重启场景下定时器继续持有回调。
    if (!widget.demo) campusEnvironment.dispose();
    themeNotifier.removeListener(_onThemeChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.demo) return;
    if (state == AppLifecycleState.detached) {
      CampusVpnLauncher.shutdownNow();
      return;
    }
    if (state == AppLifecycleState.resumed) {
      // ⚠️ 回到前台必须**立刻**补一次探测（必要时静默重认证），不能等下一个
      // 定时器 tick。
      //
      // 自动重连的两个决策定时器（10 秒快探测 / 60 秒慢探测）都是 Dart
      // `Timer.periodic`。Android 不像 iOS 那样直接挂起进程，但这些定时器在
      // 息屏/后台期间并不可靠：CPU 会被挂起、Doze 会限制网络、国产 ROM 还会
      // 冻结或清理后台进程，定时器可能被拖到几分钟甚至不再触发；更糟的是
      // 后台期间的失败会把退避阶梯推到 5 分钟（见 `_reconnectSilently`）。
      // 用户"锁屏一会儿、切回来发现校园网断了且不会自己好"正是这个表现，
      // 而"切回来"这一刻是唯一确定会发生的时机。
      //
      // 不 await：生命周期回调是同步的，检查/认证在后台自己跑；异常也不能冒到
      // 框架的生命周期分发里。意图（用户主动断开后不重连）与设置里的总闸
      // （「打开 App 后自动连接校园网」，默认关）仍由 `handleAppResumed()`
      // → `_reconnectSilently()` 内部把关 —— 那两处是唯一的判据来源。例外：
      // 设置里开着总闸、但用户在系统 VPN 授权框上误点过「取消」时，
      // `handleAppResumed()` 会解除本会话的暂停（见 `_clearSuppressionOnResume`）。
      unawaited(campusEnvironment.handleAppResumed().catchError((Object _) {}));
    }
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '稽之查',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeNotifier.value,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: widget.demo ? (_, child) => DemoMode(child: child!) : null,
      home: widget.demo
          ? const HomePage(studentId: '')
          : const AppBootstrapPage(),
    );
  }
}

/// 只记录可定位的固定类别，错误正文、堆栈、请求地址和响应均不进入控制台。
String safeErrorEvent(Object error, {required bool framework}) {
  final kind = switch (error) {
    FormatException() => 'format',
    SocketException() => 'network',
    FileSystemException() => 'storage',
    FlutterError() => 'flutter',
    StateError() => 'state',
    ArgumentError() => 'argument',
    _ => 'other',
  };
  return '[jizhicha] ${framework ? 'framework' : 'async'} error ($kind)';
}
