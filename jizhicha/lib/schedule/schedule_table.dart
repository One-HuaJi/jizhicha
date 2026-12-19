// 课表页职责：课表表格/课程块渲染，以及单元格与整表派生数据类。
part of 'schedule_page.dart';

mixin _ScheduleTableSection on _SchedulePageDataSection {
  /// 本次 build 算出来的"一屏显示"行内预算；null = 不压缩（按内容自然高度）。
  ///
  /// 只存在于单帧渲染期间：`_buildScheduleTable` 先算好，`ScheduleTimeCell` /
  /// `_buildCourseEntry` 在同一个 build 里读它。刻意**不进** `_scheduleLayout()`
  /// 的缓存键——它由设置与可用高度现算，缓存了反而会拿到上一帧的高度。
  ScheduleFitPlan? _rowPlan;

  // ==================== 课表表格 ====================

  /// 把课表渲染成 8 列表格：节次(行) × 周一~周日(列)。
  /// 同一格内若有多个课程（如同一时间多门课），会纵向堆叠。
  Widget _buildScheduleTable({required bool pure}) {
    const dayOrder = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

    // 派生布局（筛选 / 节次去重 / 冲突聚类 / 本周高亮）走缓存，见 _scheduleLayout()。
    final layout = _scheduleLayout();
    final orderedTimes = layout.orderedTimes;
    if (orderedTimes.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _s.filterByWeek ? '第${_s.currentWeek}周暂无课程安排' : '暂无课程数据',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 14,
            ),
          ),
        ),
      );
    }

    // 渲染：宽屏宽列；窄屏缩列让周一~周五可见，周六日横向滑动
    final widthCtx = context;
    return LayoutBuilder(
      builder: (context, constraints) {
        final screenWidth = constraints.maxWidth;
        final isNarrow = pure || screenWidth < 600;
        final visibleDays = _s.showWeekend ? 7 : 5;
        final timeCol = isNarrow ? 34.0 : 96.0;
        final tPad = pure ? 0.0 : (isNarrow ? 4.0 : 8.0);
        // 五天布局可横向滑到周末，不截掉周六、周日的课程。
        final dayWidth = ((screenWidth - timeCol - 2 * tPad) / visibleDays)
            .clamp(
              isNarrow ? (visibleDays == 7 ? 40.0 : 48.0) : 70.0,
              double.infinity,
            );
        final baseHeaderSize = isNarrow
            ? AppDimens.scheduleHeaderNarrow
            : AppDimens.scheduleHeaderWide;
        final startDate = _weekSelection.tableStart;
        final weekOffsetDays = (_weekSelection.viewedWeek - 1) * 7;
        final today = DateTime.now();
        final dates = List<DateTime?>.generate(
          dayOrder.length,
          (i) => startDate == null
              ? null
              : DateUtils.addDaysToDate(startDate, weekOffsetDays + i),
        );
        // 「一屏显示」：把**实际行数**（数据行 + 1 行表头，不补空大节）按可用
        // 高度等分压缩，字号随行高降档。决策与验算都在 ScheduleFitLayout(
        // 纯函数，单测直接调)。开关关闭 ⇒ compressed=false，回到改造前的
        // "按内容自然高度 + 纵向滚动"。
        final plan = ScheduleFitLayout.plan(
          enabled: _s.fitToScreenEnabled,
          // 扣掉表格外层 Padding 的上下内边距（pure 下为 0）与 1px 余量，
          // 否则算出来的总高会比可用高度多出一点点，屏幕底部永远露半行。
          availableHeight: constraints.maxHeight - (pure ? 0 : 24) - 1,
          dataRows: orderedTimes.length,
          narrow: isNarrow,
          // 课表区域被 clamp 到 1.3 倍，按实际上限做预算（不是按 1.0）。
          outerTextScale: MediaQuery.textScalerOf(
            context,
          ).scale(1).clamp(1, 1.3),
        );
        _rowPlan = plan.compressed ? plan : null;
        final cellHeight = plan.rowHeight;
        final fSize = (baseHeaderSize * plan.textScale)
            .clamp(9.0, baseHeaderSize)
            .toDouble();

        // 表头不需要一整行那么高：压缩态给它一个固定矮高度，省下来的
        // 高度全部让给数据行（见 ScheduleFitLayout.headerRowHeight）。
        final headerCellHeight = plan.compressed
            ? ScheduleFitLayout.headerRowHeight *
                  MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.3)
            : null;

        final tableRows = <TableRow>[];
        for (var rowIndex = 0; rowIndex < orderedTimes.length; rowIndex++) {
          final time = orderedTimes[rowIndex];
          tableRows.add(
            // 整张表**不画隔行底色**，所有行共用外层卡片的 surface 底色。
            //
            // 留档（这里踩过一次）：原代码写的是
            //   `rowIndex.isEven ? surface : surfaceContainerLowest.withAlpha(100)`
            // 但主题从未定义 `surfaceContainerLowest`，Flutter 的 getter 会兜底成
            // `surface`（color_scheme.dart:1248），所以两行**完全相同** ——
            // 这条"斑马纹"其实一直是死的、没生效。
            // 当时把死代码"救活"（改用已定义的 surfaceContainerLow）是错误判断：
            // 它让一个没人要的错落灰底突然出现，用户反馈"颜色又不一样更混淆了"。
            // 现在直接**删掉装饰**，不留任何可被重新激活的画法：
            // 需要无色可画时，正确的做法是删掉它，而不是替它找一个能生效的颜色。
            TableRow(
              children: [
                ScheduleTimeCell(
                  time: time,
                  mode: _s.scheduleTimeMode,
                  peakShift: _peakShiftOn,
                  isNarrow: isNarrow,
                  plan: _rowPlan,
                ),
                for (final d in dayOrder)
                  _buildDayCell(
                    layout.cells[time]?[d] ?? _ScheduleCellData.empty,
                    isNarrow,
                    cellHeight,
                  ),
              ],
            ),
          );
        }

        return SingleChildScrollView(
          scrollDirection: Axis.vertical,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Padding(
              padding: pure
                  ? EdgeInsets.zero
                  : EdgeInsets.fromLTRB(tPad, 8, tPad, 16),
              child: RepaintBoundary(
                key: _scheduleTableRepaintKey,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(widthCtx).colorScheme.surface,
                    borderRadius: pure ? null : BorderRadius.circular(16),
                    border: pure
                        ? null
                        : Border.all(
                            color: Theme.of(
                              widthCtx,
                            ).colorScheme.outlineVariant.withAlpha(180),
                          ),
                    boxShadow: pure
                        ? null
                        : [
                            BoxShadow(
                              color: Theme.of(
                                widthCtx,
                              ).colorScheme.shadow.withAlpha(18),
                              blurRadius: 16,
                              offset: const Offset(0, 4),
                            ),
                          ],
                  ),
                  child: ClipRRect(
                    borderRadius: pure
                        ? BorderRadius.zero
                        : BorderRadius.circular(16),
                    child: Table(
                      defaultColumnWidth: FixedColumnWidth(dayWidth),
                      columnWidths: {0: FixedColumnWidth(timeCol)},
                      // 同一行（同一个大节）的所有单元格统一拉伸到"该行最高内容"
                      // 的高度，这样同一大节内的课程块上下边缘对齐，不再是高矮
                      // 参差的块。
                      // 用 intrinsicHeight 而不是 fill：fill 不参与行高计算
                      // （rendering/table.dart 里直接 break），整行会塌成 0 高。
                      defaultVerticalAlignment:
                          TableCellVerticalAlignment.intrinsicHeight,
                      border: TableBorder(
                        horizontalInside: BorderSide(
                          color: Theme.of(
                            widthCtx,
                          ).colorScheme.outlineVariant.withAlpha(120),
                          width: 0.6,
                        ),
                        verticalInside: BorderSide(
                          color: Theme.of(
                            widthCtx,
                          ).colorScheme.outlineVariant.withAlpha(100),
                          width: 0.6,
                        ),
                      ),
                      children: [
                        TableRow(
                          decoration: BoxDecoration(
                            color: Theme.of(widthCtx)
                                .colorScheme
                                .surfaceContainerHighest
                                .withAlpha(180),
                          ),
                          children: [
                            _buildHeaderCell(
                              '节',
                              fontSize: fSize,
                              cellHeight: headerCellHeight,
                            ),
                            for (var i = 0; i < dayOrder.length; i++)
                              _buildHeaderCell(
                                isNarrow ? dayOrder[i][1] : dayOrder[i],
                                fontSize: fSize,
                                date: dates[i],
                                isToday: DateUtils.isSameDay(dates[i], today),
                                cellHeight: headerCellHeight,
                              ),
                          ],
                        ),
                        ...tableRows,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeaderCell(
    String text, {
    double fontSize = 13,
    DateTime? date,
    bool isToday = false,
    double? cellHeight,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final ink = isToday ? scheme.onPrimaryContainer : scheme.onSurface;
    return Container(
      height: cellHeight,
      color: isToday ? scheme.primaryContainer : null,
      padding: EdgeInsets.symmetric(
        vertical: cellHeight == null ? 8 : 0,
        horizontal: 3,
      ),
      alignment: Alignment.center,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              semanticsLabel: isToday ? '今天，$text' : null,
              style: TextStyle(
                fontWeight: isToday ? FontWeight.w800 : FontWeight.w700,
                fontSize: fontSize,
                color: ink,
              ),
            ),
            if (date != null)
              Text(
                '${date.month}/${date.day}',
                style: TextStyle(
                  fontSize: fontSize - 2,
                  color: isToday ? ink : scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 渲染一个 (节次, 星期) 单元格。
  /// [data] 里的课程分组、冲突簇、以及**每个簇自己**的本周高亮标志都已在
  /// 布局缓存里算好（见 [_scheduleLayout]），这里不再跑 parseWeekSpans 与并查集。
  Widget _buildDayCell(
    _ScheduleCellData data,
    bool isNarrow,
    double? cellHeight,
  ) {
    final courses = data.courses;
    if (courses.isEmpty) {
      return Container(
        height: cellHeight ?? AppDimens.scheduleCellMinHeight,
        alignment: Alignment.center,
        child: Text(
          '-',
          style: TextStyle(
            color: Theme.of(context).colorScheme.outline,
            fontSize: 15,
          ),
        ),
      );
    }

    final clusters = data.clusters;
    final padding = _cellPadding(cellHeight);
    final scheme = Theme.of(context).colorScheme;
    Widget block(_ScheduleCluster cluster) => cluster.courses.length == 1
        ? _buildCourseEntry(
            cluster.courses.first,
            isNarrow,
            cluster.highlighted,
          )
        : _buildGroupSummary(cluster.courses, conflict: true);

    // 同一格可能有几门分周上课的课程。等高模式需要给每门课各自的可用
    // 高度，自然高度模式下 Table 的第一遍布局则不能使用 Expanded。
    final fixed = cellHeight != null;
    final tooShort =
        fixed && (cellHeight - padding.vertical) / clusters.length < 30;
    return Container(
      padding: padding,
      height: cellHeight,
      constraints: fixed
          ? null
          : const BoxConstraints(minHeight: AppDimens.scheduleCellMinHeight),
      child: clusters.length == 1
          ? block(clusters.single)
          : tooShort
          ? _buildGroupSummary(courses, conflict: false)
          : Column(
              mainAxisSize: fixed ? MainAxisSize.max : MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < clusters.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: fixed ? 1 : 5,
                      thickness: 0.5,
                      color: scheme.outlineVariant,
                    ),
                  if (fixed)
                    Expanded(child: block(clusters[i]))
                  else
                    block(clusters[i]),
                ],
              ],
            ),
    );
  }

  /// 真正撞课使用警示色；分周课程只在无法容纳每个课块时合并入口。
  Widget _buildGroupSummary(
    List<Map<String, String>> courses, {
    required bool conflict,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final label = conflict ? '课程冲突' : '分周上课';
    final ink = conflict
        ? scheme.onErrorContainer
        : scheme.onSecondaryContainer;
    return Material(
      color: conflict ? scheme.errorContainer : scheme.secondaryContainer,
      borderRadius: _cellBlockRadius(),
      child: InkWell(
        borderRadius: _cellBlockRadius(),
        onTap: () => _showConflictDialog(courses, conflict: conflict),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
          child: LayoutBuilder(
            builder: (context, box) {
              final lineHeight =
                  MediaQuery.textScalerOf(context).scale(12) * 1.3;
              final visible = box.hasBoundedHeight
                  ? ((box.maxHeight / lineHeight).floor() - 1).clamp(
                      0,
                      courses.length,
                    )
                  : courses.length;
              return Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '${courses.length} 门${conflict ? '冲突' : '分周'}',
                        semanticsLabel: '$label，点击查看全部课程',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: ink,
                        ),
                      ),
                    ),
                  ),
                  for (final course in courses.take(visible))
                    Text(
                      course['name'] ?? '未知课程',
                      style: TextStyle(fontSize: 11, height: 1.2, color: ink),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// 冲突弹窗：逐条列出每门课的完整安排，由用户自行判断去上哪门。
  void _showConflictDialog(
    List<Map<String, String>> courses, {
    required bool conflict,
  }) {
    showDialog(
      context: context,
      builder: (ctx) {
        final colorScheme = Theme.of(ctx).colorScheme;
        return AlertDialog(
          title: Row(
            children: [
              Icon(
                conflict ? Icons.warning_amber_rounded : Icons.calendar_month,
                color: conflict ? colorScheme.error : colorScheme.primary,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                conflict ? '课程冲突' : '分周上课',
                style: const TextStyle(fontSize: 16),
              ),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: courses.length,
              itemBuilder: (ctx2, i) {
                final c = courses[i];
                final name = (c['name'] ?? '').trim();
                final teacher = (c['teacher'] ?? '').trim();
                final room = (c['room'] ?? '').trim();
                final weeks = (c['weeks'] ?? '').trim();
                return Padding(
                  padding: EdgeInsets.only(
                    bottom: i < courses.length - 1 ? 12 : 0,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${i + 1}. ${name.isNotEmpty ? name : '(未知课程)'}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '时间：${c['day'] ?? ''} ${c['time'] ?? ''}',
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (teacher.isNotEmpty)
                        Text(
                          '教师：$teacher',
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      if (room.isNotEmpty)
                        Text(
                          '地点：$room',
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      if (weeks.isNotEmpty)
                        Text(
                          '周次：$weeks',
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      if (i < courses.length - 1)
                        const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: Divider(),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('知道了'),
            ),
          ],
        );
      },
    );
  }

  /// 单元格内边距。实现见 [ScheduleCellLayout.cellPadding]（渲染层与单测共用
  /// 同一份决策，避免测试只能复刻数字）。
  EdgeInsets _cellPadding(double? cellHeight) =>
      ScheduleCellLayout.cellPadding(_s.courseCellFill, cellHeight);

  /// 格子内块状元素（课程块／冲突块）的圆角。
  /// 实现见 [ScheduleCellLayout.blockRadius]（`filled` ⇒ null ⇒ 方角铺满）。
  BorderRadius? _cellBlockRadius({double radius = 8}) =>
      ScheduleCellLayout.blockRadius(_s.courseCellFill, radius: radius);

  /// 是否开启错峰上课表（设置页开关）。渲染层统一从这里取。
  bool get _peakShiftOn => _s.peakShiftEnabled;

  /// 渲染一个课程块。
  ///
  /// [highlighted] 表示**这一个课块**属于"本周"（由它所在簇的
  /// [_ScheduleCluster.highlighted] 决定）。它是本块**唯一**的高亮手段：
  /// 只把同一块底色加深，不画任何边框 —— 这样高亮永远只作用在一个元素上，
  /// 不会出现"整格一层 + 课块一层"的双重发亮（用户明确反馈过那种观感很差）。
  ///
  /// 具体绘制搬到公开 widget [ScheduleCourseBlock]（见该文件头部的理由：
  /// part 的私有方法测不到，而"点击课块 → 弹课程详情"必须被 widget 测试点到）。
  /// **参数列表与返回类型保持不变**：本文件其它地方、以及 3 个既有测试文件
  /// 都按 `(course, [isNarrow, highlighted])` 这个形状依赖它。
  Widget _buildCourseEntry(
    Map<String, String> c, [
    bool isNarrow = false,
    bool highlighted = false,
  ]) {
    return ScheduleCourseBlock(
      course: c,
      isNarrow: isNarrow,
      highlighted: highlighted,
      settings: _s,
      // 固定行高时，课块按分配到的实际宽高排版。
      density: _rowPlan,
    );
  }
}

/// 一个"显示课块"的派生数据：同格内**周次互相重叠**的若干课程（并查集聚成一组）。
///
/// 为什么是"簇对象"而不是「clusters + 平行的 clusterHighlighted 两个列表」：
/// 平行列表靠**下标对齐**维持不变式，编译器完全帮不上忙——将来任何一次过滤、
/// 排序或插入只要漏改其中一个列表，高亮就会整体错位，而且错得非常隐蔽
/// （颜色看着正常，只是亮错了块）。把标志和它描述的那组课程绑在同一个对象上，
/// 二者在类型层面就不可能对不上；渲染侧也只能从簇上取标志，拿不到"整格标志"
/// 这种更容易用错的中间量（旧的 `_ScheduleCellData.inCurrentWeek` 已删除）。
class _ScheduleCluster {
  /// 簇内课程，保持课表数据里的原始顺序，
  /// 与旧实现 `idxs.map((i) => courses[i])` 一致。
  final List<Map<String, String>> courses;

  /// 本簇是否**至少有一门课在本周**（本周视图高亮的判据）。
  ///
  /// 粒度之所以必须下沉到"簇"而不是"整格"：同一个格里可能放着周次**不重叠**
  /// 的两门课（如 1-8 周与 9-16 周），它们会被聚成两个簇、各渲染成一个块。
  /// 按整格算一个标志时，第 3 周会把两块**一起**点亮——可第 9-16 周那门课
  /// 此刻还没开课；反之第 12 周又会把 1-8 周那门课点亮。只有按簇判"本簇内
  /// 有没有课在本周"，才与用户真正关心的"这个块这周要不要来上"一致。
  final bool highlighted;

  const _ScheduleCluster({required this.courses, required this.highlighted});
}

/// 课表某个 (节次, 星期) 单元格的派生数据。
///
/// 内容全部由课程数据派生，缓存后渲染时不再重跑 [parseWeekSpans] 与并查集
/// 冲突聚类（旧实现每门课每次 build 解析两次周次）。
class _ScheduleCellData {
  final List<Map<String, String>> courses;

  /// 按"周次是否重叠"聚好的簇，每个簇自带自己的本周高亮标志。
  final List<_ScheduleCluster> clusters;

  const _ScheduleCellData({required this.courses, required this.clusters});

  /// 单元格无课程时的占位，等价于旧实现的 `?? const []`。
  static const empty = _ScheduleCellData(courses: [], clusters: []);

  /// 计算一个单元格的冲突簇，以及**每个簇各自**的本周高亮。
  /// 每门课的周次只解析一次（旧实现解析两次：高亮一次、聚类一次）。
  factory _ScheduleCellData.compute(
    List<Map<String, String>> courses,
    int? highlightWeek,
  ) {
    final spans = courses.map((c) => parseWeekSpans(c['weeks'] ?? '')).toList();
    final n = courses.length;
    final parent = List.generate(n, (i) => i);
    int find(int x) => parent[x] == x ? x : parent[x] = find(parent[x]);
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        if (spans[i].isEmpty || spans[j].isEmpty) continue;
        if (weekSpansOverlap(spans[i], spans[j])) {
          parent[find(i)] = find(j);
        }
      }
    }
    final grouped = <int, List<int>>{};
    for (var i = 0; i < n; i++) {
      grouped.putIfAbsent(find(i), () => <int>[]).add(i);
    }
    final w = highlightWeek;
    return _ScheduleCellData(
      courses: courses,
      clusters: [
        for (final idxs in grouped.values)
          _ScheduleCluster(
            courses: [for (final i in idxs) courses[i]],
            // 判据：**簇内任意一门课**在本周即点亮本簇。
            //
            // 簇内周次是"互相重叠"的（见上面的并查集），但重叠 ≠ 同一个区间：
            // 例如 1-10 周与 5-16 周会进同一个簇，第 3 周只有前者有课、第 14 周
            // 只有后者有课。这时用 any 而不是 all，是因为用户问的是"这个块本周
            // 要不要来上"——只要簇里有一门课本周要上，这个块就该亮。
            // 用 [parseWeekSpans] 覆盖逗号分段，避免"1-4,9-12(周)"在第 11 周不亮。
            highlighted:
                w != null &&
                idxs.any(
                  (i) => spans[i].any(
                    (span) => span['start']! <= w && w <= span['end']!,
                  ),
                ),
          ),
      ],
    );
  }
}

/// 课表表格的派生布局：节次去重顺序 + 每个 (节次, 星期) 单元格的缓存数据。
class _ScheduleTableLayout {
  final List<String> orderedTimes;
  final Map<String, Map<String, _ScheduleCellData>> cells;

  const _ScheduleTableLayout({required this.orderedTimes, required this.cells});

  static const empty = _ScheduleTableLayout(orderedTimes: [], cells: {});
}
