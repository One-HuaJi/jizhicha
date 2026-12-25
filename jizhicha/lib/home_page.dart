import 'package:flutter/material.dart';

import 'campus_environment.dart';
import 'campus_map_controller.dart';
import 'demo_mode.dart';
import 'grades_page.dart';
import 'more_page.dart';
import 'schedule_page.dart';
import 'settings_page.dart';

/// 教务首页（带底部导航栏的壳）。首页课表优先显示此账号本地保存的最新学期，
/// 因此即使未连接加速器也能查看历史缓存。
///
/// 从 `main.dart` 拆出：它被多处需要（登录成功后跳转、删除账号后回首页、
/// 启动页判定），留在 `main.dart` 里会迫使其他模块反向依赖入口文件，
/// 只能靠注入回调绕开循环依赖。
class HomePage extends StatefulWidget {
  final String studentId;
  final String? initialNotice;

  const HomePage({required this.studentId, this.initialNotice, super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with SingleTickerProviderStateMixin {
  static const _duration = Duration(milliseconds: 220);
  static const _still = AlwaysStoppedAnimation<Offset>(Offset.zero);
  final _stackKey = GlobalKey();
  final _pages = <int, Widget>{};
  int _index = 0;
  int? _outgoing;
  late final AnimationController _transition;
  late final Animation<double> _fade;
  Animation<Offset> _slide = _still;

  void _onSelectTab(int i) {
    if (i == _index) return;
    if (i == 2) CampusMapController.prepare();
    final animate = !MediaQuery.disableAnimationsOf(context);
    final distance = i > _index ? 0.025 : -0.025;
    setState(() {
      _outgoing = animate ? _index : null;
      _index = i;
      _slide = animate
          ? Tween(begin: Offset(distance, 0), end: Offset.zero).animate(_fade)
          : _still;
    });
    if (animate) {
      _transition.forward(from: 0);
    } else {
      _transition.value = 1;
    }
  }

  @override
  void initState() {
    super.initState();
    _transition = AnimationController(vsync: this, duration: _duration, value: 1)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && _outgoing != null) {
          setState(() => _outgoing = null);
        }
      });
    _fade = _transition.drive(CurveTween(curve: Curves.easeOutCubic));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !DemoMode.of(context)) {
        campusEnvironment.detect();
      }
    });
    final notice = widget.initialNotice;
    if (notice != null && notice.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || DemoMode.of(context)) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(notice)));
      });
    }
  }

  @override
  void didUpdateWidget(HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.studentId != oldWidget.studentId) {
      _pages.clear();
      _index = 0;
      _outgoing = null;
      _transition.value = 1;
    }
  }

  @override
  void dispose() {
    _transition.dispose();
    super.dispose();
  }

  // 旧页在下层保持不透明，避免两个页面同时淡出时露出底色。
  // 离屏页保留滚动和筛选状态，但不再接收输入、运行帧动画或绘制。
  Widget _pane(int i) {
    final active = i == _index;
    final page = _pages[i]!;
    return Offstage(
      key: ObjectKey(page),
      offstage: !active && i != _outgoing,
      child: TickerMode(
        enabled: active,
        child: ExcludeFocus(
          excluding: !active,
          child: ExcludeSemantics(
            excluding: !active,
            child: IgnorePointer(
              ignoring: !active,
              child: FadeTransition(
                opacity: active ? _fade : kAlwaysCompleteAnimation,
                child: SlideTransition(
                  position: active ? _slide : _still,
                  child: RepaintBoundary(child: page),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // 顺序：1.学期课表 2.成绩查询 3.更多工具 4.设置（用户要求放最后）
  static const _demoTabs = <_TabSpec>[
    _TabSpec('课表', Icons.calendar_today),
    _TabSpec('成绩', Icons.grade),
  ];
  static const _tabs = <_TabSpec>[
    ..._demoTabs,
    _TabSpec('更多', Icons.apps),
    _TabSpec('设置', Icons.settings),
  ];

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final demo = DemoMode.of(context);
    final tabs = demo ? _demoTabs : _tabs;
    final studentId = demo ? '' : widget.studentId;
    Widget pageAt(int i) {
      switch (i) {
        case 0:
          return SchedulePage(studentId: studentId, preview: demo);
        case 1:
          return GradesPage(studentId: studentId, preview: demo);
        case 2:
          return MorePage(studentId: studentId);
        case 3:
          return SettingsPage(studentId: widget.studentId);
        default:
          return const SizedBox.shrink();
      }
    }

    _pages.putIfAbsent(_index, () => pageAt(_index));
    final pageStack = Stack(
      key: _stackKey,
      fit: StackFit.expand,
      clipBehavior: Clip.hardEdge,
      children: [
        for (final i in _pages.keys)
          if (i != _index) _pane(i),
        _pane(_index),
      ],
    );

    // 桌面端使用侧边导航，避免把宽屏也套成手机底部导航；手机仍保留
    // 底部导航，保证单手操作和已有用户习惯不变。
    final desktop = MediaQuery.sizeOf(context).width >= 900;
    if (desktop) {
      return Scaffold(
        body: Row(
          children: [
            SafeArea(
              child: Material(
                color: colorScheme.surfaceContainerLow,
                child: NavigationRail(
                  minWidth: 82,
                  groupAlignment: -0.55,
                  labelType: NavigationRailLabelType.all,
                  selectedIndex: _index,
                  onDestinationSelected: _onSelectTab,
                  indicatorColor: colorScheme.primaryContainer,
                  destinations: [
                    for (final t in tabs)
                      NavigationRailDestination(
                        icon: Icon(t.icon),
                        selectedIcon: Icon(t.icon),
                        label: Text(t.label),
                      ),
                  ],
                ),
              ),
            ),
            VerticalDivider(
              width: 1,
              thickness: 1,
              color: colorScheme.outlineVariant.withAlpha(110),
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1136),
                  child: pageStack,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // 底部导航常驻，不做折叠、不做隐藏（作者 2026-11-02：
    // 最下面四个课表成绩这些折叠删了，不要做折叠）。
    // 横屏以前会直接把 bottomNavigationBar 置 null —— 那等于横屏下
    // 完全没有 tab 可点，是个死角；现在横竖屏都常驻。
    return Scaffold(
      body: pageStack,
      bottomNavigationBar: _buildBottomNav(colorScheme, tabs),
    );
  }

  Widget _buildBottomNav(ColorScheme colorScheme, List<_TabSpec> tabs) {
    return NavigationBar(
      selectedIndex: _index,
      animationDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : _duration,
      onDestinationSelected: _onSelectTab,
      destinations: [
        for (final t in tabs)
          NavigationDestination(
            icon: Icon(t.icon),
            selectedIcon: Icon(t.icon, color: colorScheme.primary),
            label: t.label,
          ),
      ],
    );
  }
}

class _TabSpec {
  final String label;
  final IconData icon;
  const _TabSpec(this.label, this.icon);
}
