// 课表页职责：学期/周次/更新范围等课表操作区与手动保存课表入口。
part of 'schedule_page.dart';

typedef _ScheduleToolAction = Future<void> Function();

mixin _ScheduleToolsSection
    on _SchedulePageDataSection, _ScheduleExportSection {
  /// 自动认证教务系统是否正在进行。
  ///
  /// `_loading` 要等认证成功之后才置位，所以自动认证这段时间必须另有一个标记
  /// 来挡连点：否则两次并发登录会连着打学校网关，有风控风险。
  bool _educationAutoLoginBusy = false;
  bool get _toolsBusy => _loading || _educationAutoLoginBusy;

  List<String> _scheduleUpdateTerms() {
    final terms = <String>{...AcademicCalendar.terms, ..._terms}.toList();
    terms.sort((a, b) {
      final aIndex = AcademicCalendar.terms.indexOf(a);
      final bIndex = AcademicCalendar.terms.indexOf(b);
      if (aIndex >= 0 && bIndex >= 0) return aIndex.compareTo(bIndex);
      if (aIndex >= 0) return -1;
      if (bIndex >= 0) return 1;
      return b.compareTo(a);
    });
    return terms;
  }

  Future<void> _openManualScheduleSave() async {
    if (widget.preview || _toolsBusy) return;
    final remaining = dataSyncCooldown.remaining(SyncResource.schedule);
    if (remaining > Duration.zero) {
      showSyncCooldownMessage(SyncResource.schedule);
      return;
    }
    final selected = _selectedScheduleUpdateTerm;
    final fetchAll = selected == _allScheduleTermsValue;
    final term = fetchAll ? null : selected;
    final scopeNotice = fetchAll
        ? '本次更新所有已知学期课表'
        : term == null
        ? '本次仅手动保存最新一期已发布课表'
        : '本次仅更新 $term 课表';

    // 需求 3：刷新课表时才认证教务系统，而且先试一次**静默的自动认证**
    // （本机保存的凭据 + 本机 OCR 识别验证码）。成功就继续原来的同步流程，
    // 用户完全无感；只有确实做不到时才跳手动认证页，并把原因带过去。
    setState(() => _educationAutoLoginBusy = true);
    var sessionReady = false;
    String? autoLoginNotice;
    try {
      sessionReady = await canReuseEducationSession();
      if (!mounted) return;
      if (!sessionReady) {
        final result = await tryAutoEducationLogin(studentId: widget.studentId);
        switch (result) {
          case AutoLoginSuccess():
            sessionReady = true;
          case AutoLoginFailure(:final message):
            autoLoginNotice = message;
        }
      }
    } catch (_) {
      autoLoginNotice = '自动登录未完成，请手动登录教务系统';
    } finally {
      if (mounted) setState(() => _educationAutoLoginBusy = false);
    }

    if (sessionReady) {
      // 自动认证比原来多花几秒，用户可能已经离开这一页；离开后不能 setState。
      if (!mounted) return;
      setState(() {
        _loading = true;
        _error = null;
      });
      try {
        final result = await syncOfflineUserData(
          studentId: widget.studentId,
          syncSchedules: true,
          forceScheduleSync: true,
          fetchAllSchedules: fetchAll,
          scheduleTerm: term,
          syncGrades: false,
        );
        if (!mounted) return;
        if (result.schedulesUpdated) await _initialize();
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(result.scheduleMessage)));
        }
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('课表更新失败，请稍后重试')));
        }
      } finally {
        if (mounted) setState(() => _loading = false);
      }
      return;
    }

    if (!mounted ||
        ModalRoute.isCurrentOf(context) == false ||
        !TickerMode.getValuesNotifier(context).value.enabled) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VpnSetupPage(
          mode: AppMode.education,
          forceScheduleSync: true,
          fetchAllSchedules: fetchAll,
          scheduleTerm: term,
          syncGrades: false,
          // 自动认证的失败原因放在最前面：用户最需要知道"为什么还要手动登录"。
          initialNotice: autoLoginNotice == null
              ? scopeNotice
              : '$autoLoginNotice；$scopeNotice',
        ),
      ),
    );
    if (mounted) {
      await _initialize();
      await _detectCampusEnvironment();
    }
  }

  Future<void> _switchScheduleTerm(String term) async {
    if (!mounted ||
        _toolsBusy ||
        term == _selectedTerm ||
        !_terms.contains(term)) {
      return;
    }
    _manualTerm = term;
    await _loadLocalTerm(term);
  }

  Widget _buildScheduleTermSelector({ValueChanged<String>? onSelected}) {
    return DropdownButtonFormField<String>(
      key: ValueKey(_selectedTerm),
      decoration: const InputDecoration(
        labelText: '查看学期',
        labelStyle: TextStyle(fontSize: 12),
        border: OutlineInputBorder(),
        prefixIcon: Icon(Icons.calendar_month, size: 18),
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      initialValue: _terms.contains(_selectedTerm) ? _selectedTerm : null,
      disabledHint: _terms.isEmpty ? const Text('暂无本地课表') : null,
      isExpanded: true,
      items: [
        for (final term in _terms)
          DropdownMenuItem(
            value: term,
            child: Text(
              term,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
      ],
      onChanged: _toolsBusy || _terms.isEmpty
          ? null
          : (value) {
              if (!mounted || value == null || value == _selectedTerm) return;
              if (onSelected != null) {
                onSelected(value);
              } else {
                unawaited(_switchScheduleTerm(value));
              }
            },
    );
  }

  Widget _buildScheduleUpdateSelector({
    required List<String> updateTerms,
    required String selectedUpdateValue,
  }) {
    return DropdownButtonFormField<String>(
      key: ValueKey(
        'schedule-update-$selectedUpdateValue-${updateTerms.join('|')}',
      ),
      initialValue:
          updateTerms.contains(selectedUpdateValue) ||
              selectedUpdateValue == _latestScheduleTermsValue ||
              selectedUpdateValue == _allScheduleTermsValue
          ? selectedUpdateValue
          : _latestScheduleTermsValue,
      decoration: const InputDecoration(
        labelText: '更新范围',
        labelStyle: TextStyle(fontSize: 12),
        prefixIcon: Icon(Icons.sync, size: 18),
        border: OutlineInputBorder(),
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      isExpanded: true,
      items: [
        const DropdownMenuItem(
          value: _latestScheduleTermsValue,
          child: Text(
            '最新一期',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12),
          ),
        ),
        const DropdownMenuItem(
          value: _allScheduleTermsValue,
          child: Text(
            '所有已知学期',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12),
          ),
        ),
        ...updateTerms.map(
          (term) => DropdownMenuItem(
            value: term,
            child: Text(
              term,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ),
      ],
      onChanged: _toolsBusy
          ? null
          : (value) {
              if (!mounted || value == null) return;
              setState(() {
                _selectedScheduleUpdateTerm = value == _latestScheduleTermsValue
                    ? null
                    : value;
              });
            },
    );
  }

  Widget _buildDesktopWeekSelector(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return DropdownButtonFormField<int>(
      key: ValueKey('schedule-week-${_s.currentWeek}'),
      initialValue: _s.currentWeek,
      decoration: InputDecoration(
        labelText: _s.filterByWeek ? '按周筛选' : '查看周次',
        prefixIconConstraints: const BoxConstraints(minWidth: 36),
        prefixIcon: const Icon(Icons.view_week_outlined),
        border: const OutlineInputBorder(),
        isDense: true,
        helperStyle: TextStyle(color: colorScheme.onSurfaceVariant),
      ),
      isExpanded: true,
      items: List.generate(
        AcademicCalendar.weeksPerAcademicYear,
        (index) =>
            DropdownMenuItem(value: index + 1, child: Text('第${index + 1}周')),
      ),
      onChanged: _settings == null ? null : _selectWeek,
    );
  }

  Widget _buildDesktopScheduleTools(
    BuildContext context, {
    required List<String> updateTerms,
    required String selectedUpdateValue,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: colorScheme.outlineVariant.withAlpha(150)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // 默认窗口下给两个操作按钮留足空间，放大系统字体时可自然换行。
              final roomy = constraints.maxWidth >= 980;
              final fields = [
                SizedBox(
                  width: roomy ? 220 : 180,
                  child: _buildScheduleTermSelector(),
                ),
                SizedBox(
                  width: roomy ? 175 : 165,
                  child: _buildDesktopWeekSelector(context),
                ),
                SizedBox(
                  width: roomy ? 280 : 191,
                  child: _buildScheduleUpdateSelector(
                    updateTerms: updateTerms,
                    selectedUpdateValue: selectedUpdateValue,
                  ),
                ),
                // 同上：冷却倒计时只重建这个按钮。
                ListenableBuilder(
                  listenable: dataSyncCooldown,
                  builder: (context, _) => FilledButton.icon(
                    onPressed:
                        _toolsBusy ||
                            dataSyncCooldown.isCooling(SyncResource.schedule)
                        ? null
                        : _openManualScheduleSave,
                    icon: _toolsBusy
                        ? const SizedBox.square(
                            dimension: 17,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync, size: 18),
                    label: const Text('更新课表'),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _lastRawHtml.isEmpty
                      ? null
                      : _chooseScheduleExport,
                  icon: const Icon(Icons.save_alt, size: 18),
                  label: const Text('导出课表'),
                ),
              ];
              final content = Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: fields,
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  content,
                  const SyncCooldownIndicator(resource: SyncResource.schedule),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildCompactScheduleTools(BuildContext context) {
    final onOpen = _toolsBusy ? null : _openScheduleTools;
    final icon = _toolsBusy
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.tune, size: 18);
    final width = MediaQuery.sizeOf(context).width;
    if (width < 190 + 12 * MediaQuery.textScalerOf(context).scale(14)) {
      return IconButton(tooltip: '课表操作', onPressed: onOpen, icon: icon);
    }
    return TextButton.icon(
      onPressed: onOpen,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 40),
        textStyle: const TextStyle(
          fontSize: AppDimens.toolsTitleFont,
          fontWeight: FontWeight.w600,
        ),
      ),
      icon: icon,
      label: const Text('课表操作'),
    );
  }

  Future<void> _openScheduleTools() async {
    if (_toolsBusy ||
        widget.preview ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    final terms = _scheduleUpdateTerms();
    // 先收起操作面板，再从课表页打开登录或导出路由，避免返回时多出一层面板。
    final action = await showModalBottomSheet<_ScheduleToolAction>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (sheet) {
        void close([_ScheduleToolAction? action]) {
          if (ModalRoute.isCurrentOf(sheet) == true) {
            Navigator.pop(sheet, action);
          }
        }

        final cachedAt = _cachedAt;
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '课表操作',
                        style: Theme.of(sheet).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭课表操作',
                      onPressed: close,
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _buildScheduleTermSelector(
                  onSelected: (term) => close(() => _switchScheduleTerm(term)),
                ),
                if (cachedAt != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '上次更新：${formatCachedAt(cachedAt)}',
                      style: Theme.of(sheet).textTheme.bodySmall,
                    ),
                  ),
                const SizedBox(height: 18),
                _buildScheduleUpdateSelector(
                  updateTerms: terms,
                  selectedUpdateValue:
                      _selectedScheduleUpdateTerm ?? _latestScheduleTermsValue,
                ),
                const SizedBox(height: 18),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final half = (constraints.maxWidth - 12) / 2;
                    final width =
                        half >=
                            72 + 4 * MediaQuery.textScalerOf(context).scale(14)
                        ? half
                        : constraints.maxWidth;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        SizedBox(
                          width: width,
                          child: OutlinedButton.icon(
                            onPressed: _canStartExport
                                ? () => close(_chooseScheduleExport)
                                : null,
                            icon: const Icon(Icons.save_alt, size: 18),
                            label: const Text('导出课表'),
                          ),
                        ),
                        SizedBox(
                          width: width,
                          child: ListenableBuilder(
                            listenable: dataSyncCooldown,
                            builder: (context, _) {
                              final left = dataSyncCooldown.remaining(
                                SyncResource.schedule,
                              );
                              final seconds = (left.inMilliseconds / 1000)
                                  .ceil();
                              return FilledButton.icon(
                                onPressed: _toolsBusy || left > Duration.zero
                                    ? null
                                    : () => close(_openManualScheduleSave),
                                icon: const Icon(Icons.sync, size: 18),
                                label: Text(
                                  seconds > 0 ? '更新 (${seconds}s)' : '更新',
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
    if (action == null ||
        !mounted ||
        _toolsBusy ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    await action();
  }
}
