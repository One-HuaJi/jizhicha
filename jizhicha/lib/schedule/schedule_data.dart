// 课表页职责：加载学期数据和离线课表。
part of 'schedule_page.dart';

mixin _SchedulePageDataSection on _SchedulePageShared {
  Map<String, DateTime> _termSavedAt = const {};
  String? _manualTerm;

  Future<void> _initialize() async {
    if (widget.preview) {
      // 不读取个人课表、历史学期或原始 HTML，也不写入小组件缓存。
      _settings = AppSettings(courseColorEnabled: true);
      _terms = const [PreviewData.term];
      _selectedTerm = PreviewData.term;
      _syncWeek(DateTime.now());
      _courses = PreviewData.courses;
      _loading = false;
      return;
    }
    final settings = await AppSettings.load();
    final profile = await UserDataCacheStore.loadProfile(widget.studentId);
    if (!mounted) return;

    if (profile != null && profile.scheduleTerms.isNotEmpty) {
      final knownTerms = AcademicCalendar.cachedTerms(profile.scheduleTerms);
      final activeTerms = AcademicCalendar.startedTerms(
        knownTerms,
        now: DateTime.now(),
        semesterStart: settings.semesterStartDate,
      );
      // 重新同步数据时，保留仍有缓存的历史学期与手动浏览周。
      if (!knownTerms.contains(_manualTerm)) _manualTerm = null;
      final selectedTerm =
          _manualTerm ?? activeTerms.firstOrNull ?? knownTerms.first;
      setState(() {
        _settings = settings;
        _terms = knownTerms;
        _selectedTerm = selectedTerm;
        _loadedFromCache = true;
        _termSavedAt = profile.scheduleSavedAt;
      });
      await _loadLocalTerm(selectedTerm);
      if (mounted) {
        unawaited(
          WidgetScheduleStore.writeCurrentSchedule(
            widget.studentId,
            loadedTerm: _selectedTerm,
            loadedCourses: _courses,
          ),
        );
      }
      return;
    }

    // 兼容旧版仅保存“最新学期解析结果”的缓存。新认证完成后会自动迁移到
    // 每学期一份静态 HTML 的完整离线目录。
    final legacy = await ScheduleCacheStore.loadLatest(widget.studentId);
    if (!mounted) return;
    if (legacy != null) {
      setState(() {
        _settings = settings;
        _terms = [legacy.term];
        _selectedTerm = legacy.term;
        _syncWeek(DateTime.now());
        _courses = legacy.courses
            .map((course) => Map<String, String>.from(course))
            .toList(growable: false);
        _emptyMessage = legacy.courses.isEmpty
            ? _emptyMessageFor(legacy.term)
            : null;
        _loading = false;
        _loadedFromCache = true;
        _cachedAt = legacy.savedAt;
      });
      return;
    }

    setState(() {
      _settings = settings;
      _syncWeek(DateTime.now());
      _loading = false;
      _emptyMessage = defaultTargetPlatform == TargetPlatform.linux
          ? '暂无本地课表，请点击账号栏选择本地缓存'
          : '暂无本地课表，请连接校园网并认证后保存';
    });
  }

  String _emptyMessageFor(String term) {
    return term == AcademicCalendar.latestTerm &&
            AcademicCalendar.isBeforeLatestTermQueryDate(DateTime.now())
        // 旧版「可能是未开放查询」语气不定，且没给下一步。
        ? '本学期课表还没开放查询，等学校发布后再试'
        : '暂无课程安排';
  }

  Future<void> _loadLocalTerm(String term) async {
    setState(() {
      _selectedTerm = term;
      _cachedAt = _termSavedAt[term];
      _syncWeek(DateTime.now());
      _loading = true;
      _error = null;
      _emptyMessage = null;
      _courses = [];
      _debugHtmlPath = null;
      _showHtmlPreview = false;
      _lastRawHtml = '';
    });
    try {
      final rawHtml = await UserDataCacheStore.loadScheduleHtml(
        widget.studentId,
        term,
      );
      if (!mounted) return;
      if (rawHtml == null) {
        setState(() {
          _emptyMessage = '该学期暂无本地课表，请重新连接校园网并认证后保存';
          _loading = false;
        });
        return;
      }
      final courses = parseScheduleHtml(rawHtml);
      setState(() {
        _lastRawHtml = rawHtml;
        _courses = courses;
        _emptyMessage = courses.isEmpty ? _emptyMessageFor(term) : null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '本地课表文件无法读取，请重新连接校园网并认证后保存';
        _emptyMessage = null;
        _loading = false;
      });
    }
  }
}
