import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'campus_map_controller.dart';
import 'campus_map_data.dart';
import 'campus_map_desktop.dart';
import 'campus_map_directory.dart';
import 'campus_map_update.dart';
import 'schedule_time.dart';

final class CampusMapTarget {
  const CampusMapTarget._(this.room, this.fragment);

  final String room;
  final String fragment;

  static final _unassigned = RegExp(
    r'^(?:[-—_/….\s]+|无|暂无|未填写|待通知|另行通知|'
    r'(?:上课)?(?:教室|地点)?(?:暂未|未|待)(?:排课|安排|排|确定|定)(?:教室|地点)?|'
    r'线上(?:教学|授课|上课|课程|课)?|网课|网络(?:教学|课程|授课|课)|'
    r'在线(?:教学|课程|授课)|校外|null|n/?a|tbd)$',
    caseSensitive: false,
  );

  static CampusMapTarget? fromCourseRoom(String value) {
    final room = value.trim();
    if (room.isEmpty ||
        room.length > 128 ||
        _unassigned.hasMatch(room) ||
        room.contains('://')) {
      return null;
    }
    final multiple = RegExp(r'[、,，/;；\r\n]').hasMatch(room);
    final building = multiple ? '' : SchedulePeakShift.buildingOf(room);
    // 地点放在 URL 片段里，浏览器向本地服务请求的仍是同一份入口文件。
    final fragment = Uri(
      queryParameters: {
        'course': room,
        if (building.length >= 2 && building != room) 'building': building,
      },
    ).query;
    return CampusMapTarget._(room, fragment);
  }
}

class CampusMapPage extends StatefulWidget {
  const CampusMapPage({super.key, this.target});

  final CampusMapTarget? target;

  @override
  State<CampusMapPage> createState() => _CampusMapPageState();
}

class _CampusMapPageState extends State<CampusMapPage> {
  late final _map = CampusMapController(
    hasInitialTarget: widget.target != null,
    isVisible: () =>
        mounted &&
        !_leaving &&
        !_showingOverlay &&
        ModalRoute.isCurrentOf(context) == true &&
        !const {
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.detached,
        }.contains(WidgetsBinding.instance.lifecycleState),
  );
  final _android = defaultTargetPlatform == TargetPlatform.android && !kIsWeb;
  int _viewKey = 0;
  bool _leaving = false;
  bool _opening = false;
  bool _showingOverlay = false;
  late String _directoryQuery = widget.target?.room ?? '';
  bool _dormsOnly = false;
  String? _desktopError;
  String? _destination;

  @override
  void initState() {
    super.initState();
    if (_android) _map.waitForView();
    if (!_android && widget.target != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_desktop());
      });
    }
  }

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  Future<void> _back() async {
    if (_leaving || _showingOverlay) return;
    _leaving = true;
    try {
      if (await _map.back() || !mounted) return;
      if (ModalRoute.of(context)?.isCurrent == true &&
          Navigator.canPop(context)) {
        Navigator.pop(context);
      }
    } finally {
      _leaving = false;
    }
  }

  Future<void> _desktop() async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _desktopError = null;
    });
    try {
      final url = await CampusMapDesktop.instance.start(
        fragment: _destination ?? widget.target?.fragment,
      );
      if (!mounted) return;
      final launched = await launchUrl(
        url,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && mounted) {
        setState(() => _desktopError = '未能启动系统浏览器，请检查默认浏览器设置。');
      }
    } on Exception {
      if (mounted) setState(() => _desktopError = '地图启动失败，请重新打开。');
    } on StateError {
      if (mounted) setState(() => _desktopError = '地图资源不完整，请检查应用安装。');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _manageData() async {
    if (_opening || _showingOverlay || _leaving) return;
    _showingOverlay = true;
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: !CampusMapData.instance.allowLocalPacks,
      builder: (_) => const CampusMapDataDialog(),
    ).whenComplete(() => _showingOverlay = false);
    if (changed != true || !mounted) return;
    if (_android) {
      _retry();
    } else {
      await CampusMapDesktop.instance.close();
      if (mounted) await _desktop();
    }
  }

  Future<void> _openDirectory() async {
    if (_opening || _showingOverlay || _leaving) return;
    _showingOverlay = true;
    final fragment = await Navigator.of(context)
        .push<String>(
          MaterialPageRoute<String>(
            builder: (_) => CampusDirectoryPage(
              query: _directoryQuery,
              dormsOnly: _dormsOnly,
              onSearchChanged: (query, dormsOnly) {
                _directoryQuery = query;
                _dormsOnly = dormsOnly;
              },
              selectable: true,
            ),
          ),
        )
        .whenComplete(() => _showingOverlay = false);
    if (!mounted || fragment == null) return;
    _destination = fragment;
    if (!_android) {
      await _desktop();
      return;
    }
    _map.select(fragment);
    if (_map.phase == CampusMapPhase.failed) _retry();
  }

  void _retry() {
    if (_map.attached) {
      unawaited(_map.reload());
    } else {
      setState(() {
        _viewKey++;
      });
      _map.waitForView();
    }
  }

  Future<void> _create(AndroidViewController controller, int key) async {
    try {
      await controller.create();
    } catch (_) {
      if (mounted && key == _viewKey) {
        _map.fail('此设备无法初始化地图视图，请检查 Android 系统 WebView。');
      }
    }
  }

  Widget _nativeView() {
    final key = _viewKey;
    return PlatformViewLink(
      key: ValueKey(key),
      viewType: campusMapViewType,
      surfaceFactory: (context, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        gestureRecognizers: {
          Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
        },
        hitTestBehavior: PlatformViewHitTestBehavior.opaque,
      ),
      onCreatePlatformView: (params) {
        final view = PlatformViewsService.initExpensiveAndroidView(
          id: params.id,
          viewType: params.viewType,
          creationParams: widget.target?.fragment,
          creationParamsCodec: const StandardMessageCodec(),
          layoutDirection: TextDirection.ltr,
          onFocus: () => params.onFocusChanged(true),
        );
        view.addOnPlatformViewCreatedListener(params.onPlatformViewCreated);
        view.addOnPlatformViewCreatedListener((id) {
          if (mounted && key == _viewKey) unawaited(_map.attach(id));
        });
        unawaited(_create(view, key));
        return view;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final landscape = MediaQuery.sizeOf(context).height < 500;
    return PopScope<void>(
      canPop: !_android,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _android) unawaited(_back());
      },
      child: Scaffold(
        backgroundColor: colors.surface,
        appBar: AppBar(
          toolbarHeight: landscape ? 44 : 48,
          leading: Navigator.canPop(context)
              ? BackButton(onPressed: _back)
              : null,
          title: const Text('校园地图'),
          actions: [
            IconButton(
              tooltip: '地点目录',
              icon: const Icon(Icons.list_alt_outlined),
              onPressed: _opening ? null : _openDirectory,
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: IconButton(
                tooltip: '地图信息',
                onPressed: _opening ? null : _manageData,
                icon: const Icon(Icons.info_outline),
              ),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: _android
              ? ListenableBuilder(
                  listenable: _map,
                  child: _nativeView(),
                  builder: (context, view) => Stack(
                    fit: StackFit.expand,
                    children: [
                      IgnorePointer(
                        ignoring: _map.phase != CampusMapPhase.ready,
                        child: view!,
                      ),
                      AnimatedSwitcher(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 175),
                        switchOutCurve: Curves.easeIn,
                        switchInCurve: Curves.easeOutCubic,
                        layoutBuilder: (current, previous) => Stack(
                          fit: StackFit.expand,
                          children: [
                            for (final old in previous)
                              IgnorePointer(
                                child: ExcludeSemantics(child: old),
                              ),
                            ?current,
                          ],
                        ),
                        child: _map.phase == CampusMapPhase.ready
                            ? const SizedBox.shrink()
                            : ColoredBox(
                                color: colors.surface,
                                child: _map.phase == CampusMapPhase.failed
                                    ? CampusMapMessageView(
                                        icon: Icons.map_outlined,
                                        title: '未能打开地图',
                                        message: _map.error ?? '请重新加载。',
                                        primaryLabel: '重新加载',
                                        onPrimary: _retry,
                                        secondaryLabel: '查看地点目录',
                                        onSecondary: _openDirectory,
                                      )
                                    : Center(
                                        child: SingleChildScrollView(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const CircularProgressIndicator.adaptive(),
                                              const SizedBox(height: 14),
                                              const Text('正在加载地图…'),
                                              TextButton(
                                                onPressed: _openDirectory,
                                                child: const Text('查看地点目录'),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                              ),
                      ),
                    ],
                  ),
                )
              : CampusMapMessageView(
                  icon: Icons.map_outlined,
                  title: widget.target?.room ?? '在浏览器中查看地图',
                  message: _desktopError ?? '浏览期间请保持应用运行。',
                  primaryLabel: _opening ? '正在打开…' : '打开地图',
                  onPrimary: _opening ? null : _desktop,
                  secondaryLabel: '查看地点目录',
                  onSecondary: _openDirectory,
                ),
        ),
      ),
    );
  }
}

class CampusMapMessageView extends StatelessWidget {
  const CampusMapMessageView({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.primaryLabel,
    this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? primaryLabel;
  final VoidCallback? onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 56, color: colorScheme.primary),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: colorScheme.onSurfaceVariant),
            ),
            if (primaryLabel != null || secondaryLabel != null) ...<Widget>[
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: <Widget>[
                  if (primaryLabel != null)
                    FilledButton.icon(
                      onPressed: onPrimary,
                      icon: Icon(
                        primaryLabel == '重新加载'
                            ? Icons.refresh
                            : Icons.open_in_new,
                      ),
                      label: Text(primaryLabel!),
                    ),
                  if (secondaryLabel != null)
                    TextButton(
                      onPressed: onSecondary,
                      child: Text(secondaryLabel!),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
