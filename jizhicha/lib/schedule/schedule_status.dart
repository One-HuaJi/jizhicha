// 课表页职责：顶部账号/校园加速器状态栏、周次进度条与周次选择入口。
part of 'schedule_page.dart';

mixin _ScheduleStatusSection on _SchedulePageDataSection {
  Future<void> _handleCampusAcceleratorAction() =>
      handleCampusAcceleratorAction(context, openVpnSetup: _openVpnSetup);

  /// 学期已结束的提示条。
  Widget _buildSemesterEndedBanner(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            Icons.event_busy,
            size: 18,
            color: colorScheme.onTertiaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              // 补上"去哪里改"：设置页里那个字段就叫「开学日期」。
              '预设学期已结束。若本学期还没结束，请到设置里更新「开学日期」',
              style: TextStyle(
                fontSize: 13,
                color: colorScheme.onTertiaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _scheduleAccountSummary() {
    if (defaultTargetPlatform == TargetPlatform.linux &&
        widget.studentId.isEmpty) {
      return '离线模式 · 点击选择本地账号';
    }
    if (_loadedFromCache) {
      return '账号 ${widget.studentId} · 本地课表'
          '${_cachedAt == null ? '' : ' · ${formatCachedAt(_cachedAt!)}'}';
    }
    return '账号 ${widget.studentId} 暂无本地课表';
  }

  String _campusModeSummary() => campusEnvironment.statusSummary;

  Widget _buildScheduleAcceleratorAction(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // ⚠️ 展示层"已连接"判据：online（最强）**或**仅 acceleratorUp（隧道已建立、
    // 校园网还在确认）。它与 `_handleCampusAcceleratorAction` 里的门禁**用的是
    // 同一套**判据（那边是 `online != true && acceleratorUp != true` 才去认证页），
    // 所以不会出现「按钮写着登出、点下去却跳认证页」。
    final online = campusEnvironment.online == true;
    final connected = online || campusEnvironment.acceleratorUp;
    final busy =
        campusEnvironment.actionLoading || campusEnvironment.reconnecting;
    return OutlinedButton.icon(
      onPressed: busy ? null : _handleCampusAcceleratorAction,
      icon: busy
          ? const SizedBox.square(
              dimension: 15,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(connected ? Icons.logout : Icons.vpn_lock, size: 16),
      label: Text(
        campusEnvironment.reconnecting
            ? '重连中'
            : campusEnvironment.actionLoading
            ? '处理中…'
            : connected
            ? '登出校园加速器'
            : '连接校园网',
      ),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        // 语义色沿用原设计：完全可用=tertiary(绿)，其余(已连接待确认/断开)=primary(琥珀)。
        foregroundColor: online ? colorScheme.tertiary : colorScheme.primary,
      ),
    );
  }

  Widget _buildScheduleAccountStatus(BuildContext context, Widget toggle) {
    final colorScheme = Theme.of(context).colorScheme;
    final online = campusEnvironment.online == true;
    // 展示层三态（与 statusShort 的四分支文案对齐）：
    //   绿 tertiary  = online，完全可用（最强）；
    //   琥珀 primary = 仅 acceleratorUp，已连接但校园网仍在确认；
    //   灰 onSurfaceVariant = 无隧道，真离线。
    // 三者都只影响图标/颜色，不参与任何"能不能发请求"的门禁判断。
    final connected = online || campusEnvironment.acceleratorUp;
    final statusColor = online
        ? colorScheme.tertiary
        : connected
        ? colorScheme.primary
        : colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colorScheme.outlineVariant.withAlpha(150)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 5, 8, 5),
          child: Row(
            children: [
              Expanded(
                child: Tooltip(
                  message: '点击切换账号',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => switchToSavedAccount(
                      context,
                      currentStudentId: widget.studentId,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: colorScheme.primaryContainer,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Icon(
                                Icons.person_outline,
                                size: 19,
                                color: colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _scheduleAccountSummary(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: colorScheme.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '当前查看：${_selectedTerm.isEmpty ? '未选择学期' : _selectedTerm}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              _buildScheduleAcceleratorAction(context),
              const SizedBox(width: 8),
              Tooltip(
                message: '点击重新检测是否为校内环境',
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: campusEnvironment.checking
                      ? null
                      : _detectCampusEnvironment,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 7,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        campusEnvironment.checking
                            ? SizedBox.square(
                                dimension: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: colorScheme.primary,
                                ),
                              )
                            : Icon(
                                // 只要"已连接"就显示 wifi，绝不与
                                // "加速器已连接" 的文案自相矛盾。
                                connected ? Icons.wifi : Icons.cloud_off,
                                size: 17,
                                color: statusColor,
                              ),
                        const SizedBox(width: 6),
                        Text(
                          campusEnvironment.statusShort,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: statusColor,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Icons.refresh,
                          size: 14,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              toggle,
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCompactScheduleStatus(BuildContext context, Widget toggle) {
    final colorScheme = Theme.of(context).colorScheme;
    final online = campusEnvironment.online == true;
    // 与 _buildScheduleAccountStatus 同一套展示层三态（见那里的注释）。
    final connected = online || campusEnvironment.acceleratorUp;
    final statusColor = online
        ? colorScheme.tertiary
        : connected
        ? colorScheme.primary
        : colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 6, 0),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: '${_scheduleAccountSummary()}\n点击切换账号',
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => switchToSavedAccount(
                  context,
                  currentStudentId: widget.studentId,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        defaultTargetPlatform == TargetPlatform.linux &&
                                widget.studentId.isEmpty
                            ? _scheduleAccountSummary()
                            : _loadedFromCache
                            ? '账号 ${widget.studentId}'
                            : '账号 ${widget.studentId} · 暂无课表',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${_selectedTerm.isEmpty ? '未选择学期' : _selectedTerm} · ${_campusModeSummary()}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: connected
                              ? colorScheme.primary
                              : colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: campusEnvironment.reconnecting
                ? '重连中'
                : connected
                ? '登出校园加速器'
                : '连接校园网',
            onPressed:
                campusEnvironment.actionLoading ||
                    campusEnvironment.reconnecting
                ? null
                : _handleCampusAcceleratorAction,
            icon:
                campusEnvironment.actionLoading ||
                    campusEnvironment.reconnecting
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    connected ? Icons.logout : Icons.vpn_lock,
                    size: 20,
                    // IconButton 默认色是 onSurfaceVariant（灰），会在
                    // "加速器已连接" 时读成断开，所以"已连接"时显式给语义色。
                    // 断开时保持 null（默认灰），外观与改动前完全一致，
                    // 于是与左侧检测图标的三态配色整齐对齐。
                    color: connected
                        ? (online ? colorScheme.tertiary : colorScheme.primary)
                        : null,
                  ),
          ),
          IconButton(
            tooltip: '重新检测校园网',
            onPressed: campusEnvironment.checking
                ? null
                : _detectCampusEnvironment,
            icon: campusEnvironment.checking
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    connected ? Icons.wifi : Icons.cloud_off,
                    size: 20,
                    color: statusColor,
                  ),
          ),
          toggle,
        ],
      ),
    );
  }

  /// 本学期进度始终按系统日期计算，翻看其他周时只改变课表内容。
  Widget _buildWeekProgressBar(
    BuildContext context, {
    bool canPick = false,
    Widget? trailing,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    const total = AcademicCalendar.weeksPerAcademicYear;
    final current = _weekSelection.currentWeek;
    final viewing = _weekSelection.viewedWeek;
    final showReturn = current != null && current != viewing;
    final progress = _weekSelection.beforeSemester
        ? 0.0
        : _weekSelection.semesterEnded
        ? 1.0
        : (current ?? viewing) / total;
    final compact =
        trailing != null &&
        MediaQuery.sizeOf(context).width <
            220 + 12 * MediaQuery.textScalerOf(context).scale(12);
    final week = LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 170;
        return Row(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth * (narrow ? 0.80 : 0.75),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      canPick && showReturn ? '查看第 $viewing 周' : _weekSummary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: canPick
                            ? colorScheme.primary
                            : colorScheme.onSurface,
                      ),
                    ),
                  ),
                  if (canPick)
                    Icon(
                      Icons.arrow_drop_down,
                      size: 18,
                      color: colorScheme.primary,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: AppDimens.progressBarHeight,
                  backgroundColor: colorScheme.surfaceContainerHighest,
                ),
              ),
            ),
          ],
        );
      },
    );
    return Padding(
      padding: canPick
          ? const EdgeInsets.only(left: 14, right: 6)
          : const EdgeInsets.fromLTRB(14, 2, 14, 6),
      child: Row(
        children: [
          Expanded(
            child: canPick
                ? Tooltip(
                    message: '切换查看周次',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: _settings == null ? null : _openWeekPicker,
                      child: SizedBox(height: 44, child: week),
                    ),
                  )
                : week,
          ),
          const SizedBox(width: 6),
          if (showReturn)
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => _selectWeek(_weekSelection.currentWeek),
              child: const Text('回到本周'),
            )
          else if (!compact)
            Text(
              '共 $total 周',
              style: TextStyle(
                fontSize: 11,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ?trailing,
        ],
      ),
    );
  }

  String get _weekSummary {
    final week = _weekSelection.viewedWeek;
    final current = _weekSelection.currentWeek;
    if (_settings == null) return '正在读取周次…';
    if (_weekSelection.isHistorical) return '历史课表 · 第 $week 周';
    if (_weekSelection.beforeSemester) return '未开学 · 预览第 $week 周';
    if (_weekSelection.semesterEnded) return '学期已结束 · 查看第 $week 周';
    if (current == null) return '请检查开学日期 · 第 $week 周';
    if (week != current) return '本周第 $current 周 · 查看第 $week 周';
    return '本周第 $current 周';
  }

  Widget _buildCompactWeekChip(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final week = _s.currentWeek;
    return Tooltip(
      message: '切换查看周次',
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _openWeekPicker,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.view_week_outlined,
                size: 15,
                color: colorScheme.onPrimaryContainer,
              ),
              const SizedBox(width: 4),
              Text(
                '第$week周',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              Icon(
                Icons.arrow_drop_down,
                size: 16,
                color: colorScheme.onPrimaryContainer,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openWeekPicker() async {
    if (_settings == null || ModalRoute.isCurrentOf(context) == false) return;
    final term = _selectedTerm;
    final week = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (_) => ScheduleWeekPicker(
        viewedWeek: _weekSelection.viewedWeek,
        currentWeek: _weekSelection.currentWeek,
        tableStart: _weekSelection.tableStart,
      ),
    );
    if (!mounted || week == null || term != _selectedTerm) return;
    _selectWeek(week);
  }
}

class ScheduleWeekPicker extends StatelessWidget {
  const ScheduleWeekPicker({
    super.key,
    required this.viewedWeek,
    required this.currentWeek,
    required this.tableStart,
  });

  final int viewedWeek;
  final int? currentWeek;
  final DateTime? tableStart;

  String? get _range {
    final start = tableStart;
    if (start == null) return null;
    final monday = DateUtils.addDaysToDate(start, (viewedWeek - 1) * 7);
    final sunday = DateUtils.addDaysToDate(monday, 6);
    final label = currentWeek == viewedWeek ? '本周' : '第$viewedWeek周';
    return '$label · ${monday.month}/${monday.day}–${sunday.month}/${sunday.day}';
  }

  @override
  Widget build(BuildContext context) {
    const total = AcademicCalendar.weeksPerAcademicYear;
    const gap = 8.0;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final labelStyle = (theme.textTheme.bodyMedium ?? const TextStyle())
        .copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          fontFeatures: const [ui.FontFeature.tabularFigures()],
        );
    // 按双位周次的实际字宽排整张网格，选中态只改变颜色，不改变尺寸。
    final sample = TextPainter(
      text: TextSpan(text: '第$total周', style: labelStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final minWidth = (sample.width + 10).clamp(48.0, double.infinity);
    final height = (sample.height + 18).clamp(48.0, double.infinity);
    sample.dispose();
    final range = _range;
    void choose(int week) {
      if (ModalRoute.isCurrentOf(context) == true) Navigator.pop(context, week);
    }

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: LayoutBuilder(
        builder: (context, box) {
          final columns = ((box.maxWidth + gap) / (minWidth + gap))
              .floor()
              .clamp(1, 4);
          return CustomScrollView(
            primary: false,
            shrinkWrap: true,
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '选择周次',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (range != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              range,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (currentWeek != null && currentWeek != viewedWeek)
                        TextButton(
                          onPressed: () => choose(currentWeek!),
                          child: const Text('回到本周'),
                        ),
                    ],
                  ),
                ),
              ),
              SliverGrid.builder(
                itemCount: total,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: gap,
                  mainAxisSpacing: gap,
                  mainAxisExtent: height,
                ),
                itemBuilder: (context, index) {
                  final week = index + 1;
                  final selected = week == viewedWeek;
                  final current = week == currentWeek;
                  final radius = BorderRadius.circular(13);
                  void pick() => choose(week);
                  return Semantics(
                    key: ValueKey('schedule-week-$week'),
                    selected: selected,
                    button: true,
                    label: current ? '第$week周，本周' : '第$week周',
                    onTap: pick,
                    excludeSemantics: true,
                    child: Material(
                      color: selected
                          ? colors.primary
                          : colors.surfaceContainerHighest,
                      shape: RoundedRectangleBorder(
                        borderRadius: radius,
                        side: current && !selected
                            ? BorderSide(color: colors.primary, width: 1.5)
                            : BorderSide.none,
                      ),
                      child: InkWell(
                        borderRadius: radius,
                        onTap: pick,
                        child: Center(
                          child: Text(
                            '第$week周',
                            style: labelStyle.copyWith(
                              color: selected
                                  ? colors.onPrimary
                                  : colors.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }
}
