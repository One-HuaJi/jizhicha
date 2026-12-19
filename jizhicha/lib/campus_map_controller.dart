import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'campus_map_data.dart';

const campusMapViewType = 'com.one.huaji/offline_campus_map';
const campusMapChannelName = 'com.one.huaji/campus_map';

enum CampusMapPhase { loading, ready, failed }

final class CampusMapController extends ChangeNotifier {
  CampusMapController({
    this.isVisible,
    this.hasInitialTarget = false,
    this.startTimeout = const Duration(seconds: 38),
    this.backTimeout = const Duration(milliseconds: 900),
  });

  static const _locationChannel = MethodChannel(campusMapChannelName);
  static bool _prepared = false;

  static Future<void> prepare() async {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        _prepared) {
      return;
    }
    _prepared = true;
    try {
      await _locationChannel.invokeMethod<void>('prepareMap');
    } on Exception {
      _prepared = false;
    }
  }

  final bool Function()? isVisible;
  final bool hasInitialTarget;
  final Duration startTimeout;
  final Duration backTimeout;
  MethodChannel? _view;
  Timer? _timer;
  CampusMapPhase _phase = CampusMapPhase.loading;
  String? _error;
  bool _disposed = false;
  bool _locating = false;
  // 重载会复用原生视图，用加载序号丢弃上一轮的读包和定位授权结果。
  int _generation = 0;
  String? _selection;
  int _focusRequest = 0;

  CampusMapPhase get phase => _phase;
  String? get error => _error;
  bool get attached => _view != null;

  void waitForView() {
    if (_disposed) return;
    _timer?.cancel();
    if (_phase != CampusMapPhase.loading) {
      _phase = CampusMapPhase.loading;
      _error = null;
      notifyListeners();
    }
    _timer = Timer(startTimeout, () => fail('地图启动超时，请重新加载。'));
  }

  Future<void> attach(int id) async {
    if (_disposed) return;
    _view?.setMethodCallHandler(null);
    final channel = MethodChannel('$campusMapViewType/$id');
    _view = channel;
    channel.setMethodCallHandler((call) async {
      if (_disposed || channel != _view) return;
      switch (call.method) {
        case 'ready':
          if (_phase != CampusMapPhase.loading) return;
          _timer?.cancel();
          _phase = CampusMapPhase.ready;
          notifyListeners();
          await _focus();
        case 'failed':
          final reason = call.arguments;
          fail(reason is String && reason.isNotEmpty ? reason : '地图未能加载。');
        case 'locateAuto':
        case 'locate':
          if (_phase == CampusMapPhase.ready && !_locating) {
            await _requestLocation(
              channel,
              automatic: call.method == 'locateAuto',
            );
          }
      }
    });
    await _load(channel, 'start');
  }

  Future<void> reload() async {
    final view = _view;
    if (view != null && !_disposed) await _load(view, 'reload');
  }

  // 目录可以先于地图就绪；加载中只保留最后一次点选。
  void select(String fragment) {
    if (_disposed || fragment.isEmpty || fragment.length > 4096) return;
    _selection = fragment;
    if (_phase == CampusMapPhase.ready) unawaited(_focus());
  }

  Future<void> _focus() async {
    final selection = _selection;
    final view = _view;
    if (selection == null || view == null || _disposed) return;
    final generation = _generation;
    final request = ++_focusRequest;
    try {
      if (await view
              .invokeMethod<bool>('focus', selection)
              .timeout(const Duration(seconds: 4)) ==
          true) {
        return;
      }
    } on Exception {
      // 视图可能已被替换，新页面会在 ready 后重新定位。
    }
    if (!_disposed && generation == _generation && request == _focusRequest) {
      fail('地点未能打开，请重新加载。');
    }
  }

  Future<void> _load(MethodChannel channel, String method) async {
    final generation = ++_generation;
    _locating = false;
    _error = null;
    _phase = CampusMapPhase.loading;
    waitForView();
    notifyListeners();
    try {
      final pack = await CampusMapData.instance.current();
      if (_disposed || generation != _generation || _view != channel) return;
      await channel.invokeMethod<void>(method, pack?.files);
    } on Exception {
      if (generation == _generation) fail('无法打开地图，请重新加载。');
    }
  }

  void fail(String reason) {
    if (_disposed) return;
    _timer?.cancel();
    _generation++;
    _phase = CampusMapPhase.failed;
    _error = reason;
    notifyListeners();
  }

  Future<void> _requestLocation(
    MethodChannel channel, {
    required bool automatic,
  }) async {
    final generation = _generation;
    _locating = true;
    bool current() =>
        !_disposed && generation == _generation && _view == channel;
    // 目录可能先于地图首帧打开。不能在下一层页面背后申请权限或覆盖已选目标。
    bool eligible() =>
        (isVisible?.call() ?? true) &&
        (!automatic || (!hasInitialTarget && _selection == null));
    var allowed = false;
    try {
      if (eligible()) {
        allowed =
            await _locationChannel
                .invokeMethod<bool>('requestLocationPermission')
                .timeout(const Duration(seconds: 43)) ??
            false;
      }
    } on Exception {
      allowed = false;
    }
    if (!current()) return;
    try {
      await channel.invokeMethod<void>(
        'locationPermission',
        allowed && eligible(),
      );
    } on Exception {
      return;
    } finally {
      if (current()) _locating = false;
    }
  }

  Future<bool> back() async {
    if (_phase != CampusMapPhase.ready || _disposed) return false;
    final generation = _generation;
    var handled = false;
    try {
      handled =
          await _view?.invokeMethod<bool>('back').timeout(backTimeout) ?? false;
    } on Exception {
      // 桥接断开时允许退出当前页，但不能用旧页面的结果退出新页面。
    }
    return handled || generation != _generation || _disposed;
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _timer?.cancel();
    _view?.setMethodCallHandler(null);
    _view = null;
    super.dispose();
  }
}
