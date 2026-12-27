// 课表页库根：State 骨架、生命周期、页面 build；其余成员按职责拆到同级 part 文件。
import 'dart:async' show Timer, unawaited;
import 'dart:io' show Directory, File, Platform;
import 'dart:isolate' show Isolate;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show ValueListenable, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:gal/gal.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../academic_calendar.dart';
import '../app_documents.dart';
import '../app_mode.dart';
import '../app_settings.dart';
import '../auth_pages.dart';
import '../campus_environment.dart';
import '../campus_sync_helpers.dart';
import '../common.dart';
// 教务自动重新认证：part 文件（schedule_tools.dart）不能有自己的 import，
// 必须由库根引入，part 才能看到这几个名字。
import '../education_auto_login.dart';
import '../jwxt_client.dart';
import '../offline_sync.dart';
import '../preview_data.dart';
import '../schedule_cache_store.dart';
import '../sync_cooldown.dart';
import '../ui_constants.dart';
import '../widget_schedule_store.dart';
import '../zongce_share.dart';
import 'schedule_background_layer.dart';
import 'schedule_cell_layout.dart';
import 'schedule_course_block.dart';
import 'schedule_fit_layout.dart';
import 'schedule_ics.dart';
import 'schedule_time_cell.dart';
import 'schedule_week.dart';

part 'schedule_data.dart';
part 'schedule_diagnostics.dart';
part 'schedule_export.dart';
part 'schedule_state.dart';
part 'schedule_status.dart';
part 'schedule_table.dart';
part 'schedule_tools.dart';

// ==================== 课表页（带学期选择） ====================
class SchedulePage extends StatefulWidget {
  final String studentId;

  final bool preview;
  const SchedulePage({
    required this.studentId,
    this.preview = false,
    super.key,
  });

  @override
  State<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends State<SchedulePage>
    with
        CampusSyncHelpers<SchedulePage>,
        _SchedulePageShared,
        _SchedulePageDataSection,
        _ScheduleExportSection,
        _ScheduleStatusSection,
        _ScheduleToolsSection,
        _ScheduleTableSection,
        _ScheduleDiagnosticsSection {
  /// [CampusSyncHelpers] 需要知道当前页面对应的学号。
  @override
  String get campusStudentId => widget.studentId;

  late final AppLifecycleListener _calendarLifecycle;
  late ValueListenable<TickerModeData> _visibility;
  Timer? _calendarTimer;
  DateTime? _lastCalendarDay;

  @override
  void initState() {
    super.initState();
    if (!widget.preview) {
      appSettingsRevision.addListener(_reloadSettings);
      campusEnvironment.addListener(_refreshCampusEnvironment);
    }
    _calendarLifecycle = AppLifecycleListener(
      onResume: _checkCalendar,
      onShow: _checkCalendar,
      onHide: () => _calendarTimer?.cancel(),
    );
    _visibility = TickerMode.getValuesNotifier(context)
      ..addListener(_onVisible);
    _checkCalendar();
    // 冷却倒计时不再由整页监听：只有「更新按钮 + 冷却指示器」那一小块重建，
    // 见 SyncCooldownIndicator 与下面包住按钮的 ListenableBuilder。
    _initialize();
  }

  /// 午夜准时换日。前台运行中手动调整系统日期时，最多一分钟后校正。
  /// 没有跨日时不读取课表、不触发重建。
  void _checkCalendar() {
    if (!mounted) return;
    _calendarTimer?.cancel();
    final now = DateTime.now();
    final day = DateUtils.dateOnly(now);
    if (_lastCalendarDay != day) {
      _lastCalendarDay = day;
      if (_settings != null) {
        setState(() => _syncWeek(now));
        unawaited(_refreshActiveSchedule());
      }
    }
    final midnight = DateTime(now.year, now.month, now.day + 1);
    final remaining = midnight.difference(now);
    const minute = Duration(minutes: 1);
    _calendarTimer = Timer(
      remaining < minute ? remaining : minute,
      _checkCalendar,
    );
  }

  @override
  Future<void> _refreshActiveSchedule() async {
    if (widget.preview || !_loadedFromCache || _loading) return;
    final active = AcademicCalendar.startedTerms(
      _terms,
      now: DateTime.now(),
      semesterStart: _s.semesterStartDate,
    ).firstOrNull;
    if (_manualTerm == null && active != null && active != _selectedTerm) {
      await _loadLocalTerm(active);
      if (!mounted) return;
    }
    await WidgetScheduleStore.writeCurrentSchedule(
      widget.studentId,
      loadedTerm: _selectedTerm,
      loadedCourses: _courses,
    );
  }

  // 只在跨日后重新显示时校对课表，避免切换标签就重建整张表。
  void _onVisible() {
    if (_visibility.value.enabled &&
        !DateUtils.isSameDay(_lastCalendarDay, DateTime.now())) {
      _checkCalendar();
    }
  }

  @override
  void activate() {
    super.activate();
    _visibility.removeListener(_onVisible);
    _visibility = TickerMode.getValuesNotifier(context)
      ..addListener(_onVisible);
    _onVisible();
  }

  @override
  void dispose() {
    _visibility.removeListener(_onVisible);
    _calendarTimer?.cancel();
    _calendarLifecycle.dispose();
    if (!widget.preview) {
      appSettingsRevision.removeListener(_reloadSettings);
      campusEnvironment.removeListener(_refreshCampusEnvironment);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 900;
    final pure =
        Theme.of(context).platform == TargetPlatform.android &&
        compact &&
        size.height < 500 &&
        size.width > size.height;
    return Scaffold(
      // 课表页没有 AppBar，必须自己避开 Android 状态栏；否则账号摘要
      // 会从屏幕顶部开始绘制，被时间、电量和网络图标覆盖。
      body: SafeArea(
        top: !pure,
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final contentWidth = constraints.maxWidth;
            // 背景图（设置项 scheduleBackgroundPath）铺在**所有 RepaintBoundary
            // 之外**：导出截图取的是 `_scheduleTableRepaintKey`（表格卡片自身，
            // 见 schedule_export.dart），而这一层在它之外的更外层，
            // 因此导出的图片里永远没有背景图（作者明确要求）。
            // 细节见 schedule_background_layer.dart。
            final tableContent = ScheduleBackgroundLayer(
              path: widget.preview ? '' : _s.scheduleBackgroundPath,
              child: RepaintBoundary(
                key: _scheduleRepaintKey,
                child: ColoredBox(
                  // 刻意透明：底板（背景图 + 可读性遮罩，或"没设背景"时的
                  // 主题底色）由 ScheduleBackgroundLayer 负责画，
                  // 这一层只承载内容，避免把照片盖掉。
                  color: Colors.transparent,
                  child: _error != null
                      ? _buildErrorView(context)
                      : _courses.isEmpty
                      ? Center(
                          child: Text(
                            _loading
                                ? '正在读取本地课表…'
                                : (_emptyMessage ?? '暂无本地课表数据'),
                            style: TextStyle(
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : MediaQuery.withClampedTextScaling(
                          // 课表是密集网格：系统"最大字体"会把课表内 10px 的基础
                          // 字号放大到挤成竖排单字。这里只限制课表区域的放大上限，
                          // 其它页面仍完全跟随系统字号。
                          maxScaleFactor: 1.3,
                          child: _buildScheduleTable(pure: pure),
                        ),
                ),
              ),
            );
            if (pure && !widget.preview) {
              return Center(
                child: SizedBox(width: contentWidth, child: tableContent),
              );
            }
            final header = _buildScheduleHeader(context, compact: compact);
            return Column(
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * 0.5,
                  ),
                  child: SingleChildScrollView(
                    child: Center(
                      child: SizedBox(width: contentWidth, child: header),
                    ),
                  ),
                ),
                if (_weekSelection.semesterEnded && !widget.preview)
                  Center(
                    child: SizedBox(
                      width: contentWidth,
                      child: _buildSemesterEndedBanner(context),
                    ),
                  ),
                const Divider(height: 1),
                Expanded(
                  child: Center(
                    child: SizedBox(width: contentWidth, child: tableContent),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// 折叠后仍保留可点选的周次和学期摘要。
  Widget _buildScheduleHeader(BuildContext context, {required bool compact}) {
    final toggle = _buildScheduleHeaderToggle(context);
    if (widget.preview) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 14, right: 8),
            child: Row(
              children: [
                const Expanded(child: Text('示例课表')),
                _buildCompactWeekChip(context),
                toggle,
              ],
            ),
          ),
          if (!_headerCollapsed) _buildWeekProgressBar(context),
        ],
      );
    }
    if (_headerCollapsed) {
      return Row(
        children: [
          Expanded(child: _buildScheduleHeaderSummary(context)),
          toggle,
        ],
      );
    }
    return Column(
      children: [
        if (compact)
          _buildCompactScheduleStatus(context, toggle)
        else
          _buildScheduleAccountStatus(context, toggle),
        _buildWeekProgressBar(
          context,
          canPick: compact,
          trailing: compact ? _buildCompactScheduleTools(context) : null,
        ),
        if (!compact)
          _buildDesktopScheduleTools(
            context,
            updateTerms: _scheduleUpdateTerms(),
            selectedUpdateValue:
                _selectedScheduleUpdateTerm ?? _latestScheduleTermsValue,
          ),
      ],
    );
  }

  /// 折叠态下的摘要行：当前周次 + 学期。
  Widget _buildScheduleHeaderSummary(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      child: InkWell(
        onTap: _settings == null ? null : _openWeekPicker,
        child: Text(
          '$_weekSummary · $_selectedTerm',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ),
    );
  }

  /// 展开时复用账号行，折叠时复用周次摘要行。
  Widget _buildScheduleHeaderToggle(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final collapsed = _headerCollapsed;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => setState(() => _headerCollapsed = !collapsed),
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              collapsed ? '展开' : '收起',
              style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
            ),
            Icon(
              collapsed ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up,
              size: 16,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
