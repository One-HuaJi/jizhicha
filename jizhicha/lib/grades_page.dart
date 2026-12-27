import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import 'academic_calendar.dart';
import 'app_mode.dart';
import 'app_settings.dart';
import 'auth_pages.dart';
import 'campus_environment.dart';
import 'campus_sync_helpers.dart';
import 'common.dart';
import 'education_auto_login.dart';
import 'offline_sync.dart';
import 'preview_data.dart';
import 'schedule_cache_store.dart';
import 'sync_cooldown.dart';

typedef GradeSnapshot = ({
  CachedUserData? profile,
  List<Map<String, String>> grades,
  AppSettings settings,
});

Future<GradeSnapshot> _readGradeSnapshot(String studentId) async {
  final profile = await UserDataCacheStore.loadProfile(studentId, strict: true);
  final grades = await UserDataCacheStore.loadGrades(
    studentId,
    strict: true,
    expectFile: profile?.hasGrades == true,
  );
  return (profile: profile, grades: grades, settings: await AppSettings.load());
}

class GradesPage extends StatefulWidget {
  final String studentId;

  final bool preview;
  final Future<GradeSnapshot> Function(String) loadSnapshot;
  final Future<OfflineSyncResult?> Function(GradeSyncScope, String?)? refresh;

  const GradesPage({
    required this.studentId,
    this.preview = false,
    this.loadSnapshot = _readGradeSnapshot,
    this.refresh,
    super.key,
  });

  @override
  State<GradesPage> createState() => _GradesPageState();
}

class _GradesPageState extends State<GradesPage>
    with CampusSyncHelpers<GradesPage> {
  /// [CampusSyncHelpers] 需要知道当前页面对应的学号。
  @override
  String get campusStudentId => widget.studentId;
  static const _latestGradeTermsValue = '__latest_grade_term__';
  static const _allGradeTermsValue = '__all_grade_terms__';
  List<Map<String, String>> _grades = [];
  bool _loading = false;
  bool _retryLocal = false;
  String? _error;
  AppSettings? _settings;
  CachedUserData? _gradeProfile;
  DateTime? get _cachedAt => _gradeProfile?.gradeTimeFor(
    _settings?.gradeTermFilterEnabled == true ? _selectedGradeTerm : null,
  );
  bool _hasSavedSnapshot = false;
  String? _selectedGradeUpdateTerm;
  String? _selectedGradeTerm;
  // 折叠状态：默认两个分组都展开；点击分组标题可切换
  bool _showDone = true;
  bool _showRetry = true;

  @override
  void initState() {
    super.initState();
    if (!widget.preview) {
      appSettingsRevision.addListener(_reloadDisplaySettings);
      campusEnvironment.addListener(_refreshCampusEnvironment);
    }
    // 冷却倒计时不再由整页监听：只有「更新按钮 + 冷却指示器」那一小块重建，
    // 见 SyncCooldownIndicator 与下面包住按钮的 ListenableBuilder。
    if (widget.preview) {
      _grades = PreviewData.grades;
      _hasSavedSnapshot = true;
      _settings = AppSettings();
    } else {
      _loadLocal();
    }
  }

  @override
  void dispose() {
    if (!widget.preview) {
      appSettingsRevision.removeListener(_reloadDisplaySettings);
      campusEnvironment.removeListener(_refreshCampusEnvironment);
    }
    super.dispose();
  }

  void _refreshCampusEnvironment() {
    if (mounted) setState(() {});
    if (mounted && campusEnvironment.consumeDropDetected()) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('校园网已断开，请重新连接')));
    }
  }

  Future<void> _openAcceleratorSetup() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => VpnSetupPage(mode: AppMode.education)),
    );
    if (mounted) await campusEnvironment.detect();
  }

  /// 手动刷新成绩默认只请求最新学期；可切换为指定学期或全部已知学期。
  /// 校园内网和当前教务会话都有效时直接请求，不重复打开认证页；会话失效时
  /// 先试一次静默的自动认证（需求 3），只有确实做不到才跳手动认证页。
  Future<void> _openGradeUpdate() async {
    if (widget.preview || _loading) return;
    if (dataSyncCooldown.isCooling(SyncResource.grade)) {
      showSyncCooldownMessage(SyncResource.grade);
      return;
    }
    final selected = _selectedGradeUpdateTerm;
    final fetchAll = selected == _allGradeTermsValue;
    final term = fetchAll || selected == null ? null : selected;
    final scope = fetchAll ? GradeSyncScope.all : GradeSyncScope.latest;
    // 从认证开始就锁定本次更新范围，已展示的成绩仍可筛选和查看。
    setState(() {
      _loading = true;
      _error = null;
      _retryLocal = false;
    });
    try {
      final result = await (widget.refresh ?? _syncGrades)(scope, term);
      if (!mounted) return;
      if (result != null && !result.gradesUpdated) {
        setState(() => _error = result.gradeMessage);
        return;
      }
      final loaded = await _loadLocal();
      if (mounted && loaded && result != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(result.gradeMessage)));
      }
    } catch (_) {
      if (mounted) setState(() => _error = '成绩更新失败，请检查网络和教务登录状态');
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Future<OfflineSyncResult?> _syncGrades(
    GradeSyncScope scope,
    String? term,
  ) async {
    var sessionReady = await canReuseEducationSession();
    if (!mounted) return null;
    String? autoLoginNotice;
    if (!sessionReady) {
      final result = await tryAutoEducationLogin(studentId: widget.studentId);
      if (!mounted) return null;
      switch (result) {
        case AutoLoginSuccess():
          sessionReady = true;
        case AutoLoginFailure(:final message):
          autoLoginNotice = message;
      }
    }
    if (sessionReady) {
      return syncOfflineUserData(
        studentId: widget.studentId,
        syncSchedules: false,
        gradeSyncScope: scope,
        gradeTerm: term,
        syncGrades: true,
      );
    }

    final scopeNotice = scope == GradeSyncScope.all
        ? '更新全部已知学期的成绩'
        : term == null
        ? '更新最新学期的成绩'
        : '更新 $term 的成绩';
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VpnSetupPage(
          mode: AppMode.education,
          gradeSyncScope: scope,
          syncSchedules: false,
          gradeTerm: term,
          // 自动认证的失败原因放在最前面：用户最需要知道"为什么还要手动登录"。
          initialNotice: autoLoginNotice == null
              ? scopeNotice
              : '$autoLoginNotice；$scopeNotice',
        ),
      ),
    );
    return null;
  }

  Future<void> _handleCampusAcceleratorAction() =>
      handleCampusAcceleratorAction(
        context,
        openVpnSetup: _openAcceleratorSetup,
      );

  void _reloadDisplaySettings() {
    AppSettings.load().then((settings) {
      if (mounted) setState(() => _settings = settings);
    });
  }

  List<String> _availableGradeTerms() {
    final terms = _grades
        .map((grade) => (grade['term'] ?? '').trim())
        .where((term) => term.isNotEmpty)
        .toSet()
        .toList();
    terms.sort((a, b) => _termSortKey(b).compareTo(_termSortKey(a)));
    return terms;
  }

  List<String> _availableGradeUpdateTerms() {
    final terms = <String>{
      ...AcademicCalendar.terms,
      ..._availableGradeTerms(),
    }.toList();
    terms.sort((a, b) => _termSortKey(b).compareTo(_termSortKey(a)));
    return terms;
  }

  Future<bool> _loadLocal() async {
    if (widget.preview || !mounted) return false;
    if (!_loading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final snapshot = await widget.loadSnapshot(widget.studentId);
      final profile = snapshot.profile;
      final data = snapshot.grades;
      final s = snapshot.settings;
      if (mounted) {
        setState(() {
          _grades = data;
          _settings = s;
          _gradeProfile = profile;
          _hasSavedSnapshot = profile?.hasGrades == true;
          final terms = data
              .map((grade) => (grade['term'] ?? '').trim())
              .where((term) => term.isNotEmpty)
              .toSet();
          if (_selectedGradeTerm != null &&
              _selectedGradeTerm != '全部学期' &&
              !terms.contains(_selectedGradeTerm)) {
            _selectedGradeTerm = null;
          }
          _loading = false;
          _retryLocal = false;
        });
      }
      return true;
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = '未能读取已保存的成绩';
          _retryLocal = true;
          _loading = false;
        });
      }
      return false;
    }
  }

  PreferredSizeWidget _buildAppBar() {
    if (widget.preview) {
      return AppBar(title: const Text('示例成绩'));
    }
    // ⚠️ 展示层"已连接"判据：online（最强）**或**仅 acceleratorUp（隧道已建立、
    // 校园网还在确认）。它与 `_handleCampusAcceleratorAction` 里的门禁**用的是
    // 同一套**判据（那边是 `online != true && acceleratorUp != true` 才去认证页），
    // 所以不会出现「按钮写着登出、点下去却跳认证页」。
    final connected =
        campusEnvironment.online == true || campusEnvironment.acceleratorUp;
    // 预留图标、间隔和标题宽度，字号放大时也切成图标操作。
    final compact =
        MediaQuery.sizeOf(context).width <
        160 + 16 * MediaQuery.textScalerOf(context).scale(15);
    final busy = campusEnvironment.checking || campusEnvironment.reconnecting;
    final actionLabel = campusEnvironment.reconnecting
        ? '重连中'
        : campusEnvironment.checking
        ? '正在检测校园网'
        : connected
        ? '登出校园加速器'
        : '连接校园网';
    final actionIcon = busy
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(connected ? Icons.logout : Icons.vpn_lock, size: 20);
    final onNetwork = busy ? null : _handleCampusAcceleratorAction;
    void switchAccount() =>
        switchToSavedAccount(context, currentStudentId: widget.studentId);
    return AppBar(
      title: const Text('本地成绩'),
      actions: [
        if (compact) ...[
          IconButton(
            tooltip: '切换用户',
            onPressed: switchAccount,
            icon: const Icon(Icons.switch_account),
          ),
          IconButton(
            tooltip: actionLabel,
            onPressed: onNetwork,
            icon: actionIcon,
          ),
        ] else ...[
          TextButton.icon(
            onPressed: switchAccount,
            icon: const Icon(Icons.switch_account, size: 18),
            label: const Text('切换用户'),
          ),
          TextButton.icon(
            onPressed: onNetwork,
            icon: actionIcon,
            label: Text(actionLabel),
          ),
        ],
      ],
    );
  }

  Widget _buildGradeUpdateControls() {
    final terms = _availableGradeUpdateTerms();
    final selected = _selectedGradeUpdateTerm ?? _latestGradeTermsValue;
    final selectedValue =
        selected == _allGradeTermsValue ||
            selected == _latestGradeTermsValue ||
            terms.contains(selected)
        ? selected
        : _latestGradeTermsValue;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: ValueKey(
                    'grade-update-$selectedValue-${terms.join('|')}',
                  ),
                  isExpanded: true,
                  initialValue: selectedValue,
                  decoration: const InputDecoration(
                    labelText: '更新学期',
                    prefixIcon: Icon(Icons.sync),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: _latestGradeTermsValue,
                      child: Text('最新学期'),
                    ),
                    const DropdownMenuItem(
                      value: _allGradeTermsValue,
                      child: Text('所有已知学期'),
                    ),
                    ...terms.map(
                      (term) =>
                          DropdownMenuItem(value: term, child: Text(term)),
                    ),
                  ],
                  onChanged: _loading
                      ? null
                      : (value) {
                          if (value == null) return;
                          setState(() {
                            _selectedGradeUpdateTerm =
                                value == _latestGradeTermsValue ? null : value;
                          });
                        },
                ),
              ),
              const SizedBox(width: 8),
              // 冷却状态只影响这个按钮的可用性，用 ListenableBuilder 局部重建，
              // 避免冷却倒计时每秒 setState 触发整页（含成绩归档）重建。
              ListenableBuilder(
                listenable: dataSyncCooldown,
                builder: (context, _) => OutlinedButton.icon(
                  onPressed:
                      _loading || dataSyncCooldown.isCooling(SyncResource.grade)
                      ? null
                      : _openGradeUpdate,
                  icon: _loading
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cloud_download, size: 18),
                  label: Text(_loading ? '更新中' : '更新成绩'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: SyncCooldownIndicator(resource: SyncResource.grade),
          ),
          if (_error case final message?)
            Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      message,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                  ListenableBuilder(
                    listenable: dataSyncCooldown,
                    builder: (context, _) => TextButton(
                      onPressed:
                          _loading ||
                              (!_retryLocal &&
                                  dataSyncCooldown.isCooling(
                                    SyncResource.grade,
                                  ))
                          ? null
                          : _retryLocal
                          ? _loadLocal
                          : _openGradeUpdate,
                      child: Text(_retryLocal ? '重新读取' : '重试'),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildGradeTermSelector(AppSettings settings) {
    if (!settings.gradeTermFilterEnabled) return const SizedBox.shrink();
    final terms = _availableGradeTerms();
    final selected =
        _selectedGradeTerm != null && terms.contains(_selectedGradeTerm)
        ? _selectedGradeTerm!
        : '全部学期';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: DropdownButtonFormField<String>(
        key: ValueKey('grade-term-$selected-${terms.join('|')}'),
        initialValue: selected,
        decoration: const InputDecoration(
          labelText: '成绩学期',
          prefixIcon: Icon(Icons.filter_list),
          border: OutlineInputBorder(),
        ),
        items: [
          const DropdownMenuItem(value: '全部学期', child: Text('全部学期')),
          ...terms.map(
            (term) => DropdownMenuItem(value: term, child: Text(term)),
          ),
        ],
        onChanged: (value) {
          if (value == null) return;
          setState(() {
            _selectedGradeTerm = value == '全部学期' ? null : value;
          });
        },
      ),
    );
  }

  /// 把成绩归档：
  /// - 数字得分 >= 60 → "已完成"
  /// - 文字评分（优/良/合格/中等/及格/通过/优秀/良好）→ "已完成"
  /// - 数字得分 < 60 或 "不合格/不及格/未通过/缓考(不及格)" → "历史补考/重修"
  /// 并按「课程名称 + 学分 + 课程性质 + 课程编码 + 开课学期」五字段
  /// 合并为同一门课（同一门课可能在多个学期出现，取最高分代表成绩）。
  ///
  /// [gpa]（`cells[8]`，`jwxt_client.dart:1267`）跟着「代表成绩」一起走：
  /// 只有当某条记录的成绩被选为最高分时，它的绩点才会覆盖旧值 ——
  /// 否则会出现「成绩是 72、绩点却是 55 分那次的 0」这种错配。
  /// 老版本缓存里没有 `gpa` 键时按空串处理（统计层会跳过该记录，见
  /// [computeWeightedGpa]）。
  static List<_GradeArchive> _archiveGrades(List<Map<String, String>> grades) {
    const keyFields = ['course', 'credit', 'courseType', 'code', 'term'];
    final map = <String, _GradeArchive>{};
    for (final g in grades) {
      final key = keyFields.map((k) => (g[k] ?? '').trim()).join('|');
      final gradeText = (g['grade'] ?? '').trim();
      final failed = isGradeFail(gradeText);

      // 取"代表成绩"：数字优先，否则用原文。
      final score = double.tryParse(gradeText);
      final displayGrade = score != null ? gradeText : gradeText;

      final existing = map[key];
      if (existing == null) {
        map[key] = _GradeArchive(
          course: (g['course'] ?? '').trim(),
          credit: (g['credit'] ?? '').trim(),
          courseType: (g['courseType'] ?? '').trim(),
          code: (g['code'] ?? '').trim(),
          term: (g['term'] ?? '').trim(),
          grade: displayGrade,
          gpa: (g['gpa'] ?? '').trim(),
          isFail: failed,
        );
      } else {
        // 同一门课（五字段一致）若出现过更高分，则代表成绩取最高分；
        // 只要任意一次未通过，归入"历史补考/重修"。
        final existingScore = double.tryParse(existing.grade);
        if (score != null && (existingScore == null || score > existingScore)) {
          existing.grade = gradeText;
          existing.gpa = (g['gpa'] ?? '').trim();
        } else if (score == null &&
            existingScore == null &&
            displayGrade.isNotEmpty) {
          // 两边都是文字：用文字长度当排序 key（仅在两个非数字时兜底）
          if (displayGrade.length > existing.grade.length) {
            existing.grade = displayGrade;
            existing.gpa = (g['gpa'] ?? '').trim();
          }
        }
        if (failed) existing.isFail = true;
      }
    }
    return map.values.toList();
  }

  /// 把学期字符串（如 "2024-2025-1" / "2024-2025-2" / "2024-2025"）转成可比较的整数键：
  /// 学年 × 10 + 学期序号，缺学期序号视为 1。返回越大越靠前。
  static int _termSortKey(String term) {
    final m =
        RegExp(r'(\d{4})\s*-\s*(\d{4})\s*-\s*(\d+)').firstMatch(term) ??
        RegExp(r'(\d{4})\s*-\s*(\d{4})').firstMatch(term) ??
        RegExp(r'(\d{4})').firstMatch(term);
    if (m == null) return 0;
    if (m.groupCount >= 3) {
      return int.parse(m.group(1)!) * 10 + int.parse(m.group(3)!);
    }
    return int.parse(m.group(1)!) * 10 + 1;
  }

  void _sortByTermDesc(List<_GradeArchive> list) {
    list.sort((a, b) => _termSortKey(b.term).compareTo(_termSortKey(a.term)));
  }

  // ==================== 成绩归档派生缓存 ====================
  // 归档（按五字段合并 + 取最高分）+ 分组（已完成 / 补考重修）+ 按学年排序，
  // 旧实现每次 build 都全量重跑——包括只切换"已完成/补考"折叠开关的 setState。
  //
  // 缓存失效条件（只有下面 3 项变化才重算）：
  //   1) _grades 整体被替换（重新同步 / 读到本地缓存）；
  //   2) 生效的学期筛选值 —— 由 _selectedGradeTerm 与 gradeTermFilterEnabled
  //      共同决定，尚未筛选时两页都是 null，结果一致所以可共用同一份缓存；
  //   3) gradeSortByYear —— 是否按学年从新到旧排序。
  // 折叠开关、冷却倒计时等 setState 都直接复用缓存。
  // 刻意用「可空字段 + 显式比较」而不是 late final：那种写法第一次算完就永不
  // 刷新，重新同步或切换学期后会显示旧成绩。
  List<Map<String, String>>? _archiveSource;
  String? _archiveTerm;
  bool? _archiveSortByYear;
  List<_GradeArchive> _archiveAll = const [];
  List<_GradeArchive> _archiveDone = const [];
  List<_GradeArchive> _archiveRetry = const [];
  // 统计结果：与归档同生命周期，在 _ensureArchiveCache 里一次性算完，
  // build 只读字段（避免每次 setState 重跑加权）。
  //   _archiveGpa = 加权平均绩点，null 表示没有可计入的记录（显示「—」）。
  //   _archiveMajorFailCount = 专业课挂科门数（按课程身份去重，一门最多 1 门）。
  double? _archiveGpa;
  int _archiveMajorFailCount = 0;

  void _ensureArchiveCache(String? selectedTerm, bool sortByYear) {
    if (identical(_archiveSource, _grades) &&
        _archiveTerm == selectedTerm &&
        _archiveSortByYear == sortByYear) {
      return;
    }
    final gradesForDisplay = selectedTerm == null
        ? _grades
        : _grades
              .where((grade) => (grade['term'] ?? '').trim() == selectedTerm)
              .toList(growable: false);
    final archived = _archiveGrades(gradesForDisplay);
    final done = archived.where((a) => !a.isFail).toList();
    final retry = archived.where((a) => a.isFail).toList();
    if (sortByYear) {
      _sortByTermDesc(done);
      _sortByTermDesc(retry);
    }
    _archiveSource = _grades;
    _archiveTerm = selectedTerm;
    _archiveSortByYear = sortByYear;
    _archiveAll = archived;
    _archiveDone = done;
    _archiveRetry = retry;
    // 统计口径与列表一致：走同一份归档（=同一份学期筛选结果），
    // 口径细节见文件末尾的 computeWeightedGpa / countMajorCourseFails。
    final statRecords = archived
        .map((a) => a.toStatRecord())
        .toList(growable: false);
    _archiveGpa = computeWeightedGpa(statRecords);
    _archiveMajorFailCount = countMajorCourseFails(statRecords);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    if (_loading && _settings == null && _grades.isEmpty) {
      return Scaffold(
        appBar: _buildAppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (!_hasSavedSnapshot || _grades.isEmpty) {
      return Scaffold(
        appBar: _buildAppBar(),
        body: ListView(
          padding: const EdgeInsets.symmetric(vertical: 12),
          children: [
            if (_hasSavedSnapshot && _cachedAt != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '账号 ${widget.studentId} · 本地保存于 '
                    '${formatCachedAt(_cachedAt!)}',
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            _buildGradeUpdateControls(),
            if (_error == null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 32,
                ),
                child: Text(
                  _hasSavedSnapshot
                      ? '本地成绩为空'
                      : defaultTargetPlatform == TargetPlatform.linux
                      ? '暂无本地成绩，请点击「切换用户」选择本地缓存'
                      : '暂无本地成绩，请连接校园网并认证后保存',
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                  textAlign: TextAlign.center,
                ),
              ),
          ],
        ),
      );
    }
    final settings = _settings ?? AppSettings();
    final selectedTerm = settings.gradeTermFilterEnabled
        ? _selectedGradeTerm
        : null;
    // 归档 / 分组 / 排序走缓存，见 _ensureArchiveCache。
    _ensureArchiveCache(selectedTerm, settings.gradeSortByYear);
    final archived = _archiveAll;
    final done = _archiveDone;
    final retry = _archiveRetry;

    return Scaffold(
      appBar: _buildAppBar(),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          if (!widget.preview) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                '账号 ${widget.studentId}'
                '${_cachedAt == null ? '' : ' · ${formatCachedAt(_cachedAt!)}'}',
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            _buildGradeUpdateControls(),
          ],
          _buildGradeTermSelector(settings),
          _buildGradeStatsCard(),
          if (settings.gradeCategoryEnabled) ...[
            _buildArchiveSection(
              '已完成',
              done,
              colorScheme.primary,
              _showDone,
              (v) => setState(() => _showDone = v),
            ),
            _buildArchiveSection(
              '历史补考/重修',
              retry,
              colorScheme.error,
              _showRetry,
              (v) => setState(() => _showRetry = v),
            ),
          ] else
            _buildArchiveSection(
              '全部成绩',
              archived,
              colorScheme.primary,
              true,
              (_) {},
            ),
        ],
      ),
    );
  }

  /// 成绩统计卡（成绩页顶部，紧随学期筛选）：GPA + 挂科总数 + 专业课挂科。
  ///
  /// - GPA 口径：全部课程 · Σ(学分×绩点)/Σ学分（公共选修计入、重修取最高分），
  ///   无可用数据时显示「—」。见 [computeWeightedGpa]。
  /// - 「挂科总数」= 与下方「历史补考/重修」分组标题同一个数（全部课程，
  ///   按归档记录条数），此处只是把它抬到显眼位置，语义未改。
  /// - 「专业课挂科」是**独立指标**：只算课程性质含「必修」的课程，
  ///   且按课程身份去重（一门最多 1 门），不并入上面的总数。
  ///   见 [countMajorCourseFails] / [isMajorCourseByCourseType]。
  Widget _buildGradeStatsCard() {
    final colorScheme = Theme.of(context).colorScheme;
    final gpaText = formatGpaText(_archiveGpa);
    final totalFails = _archiveRetry.length;
    return Card(
      color: colorScheme.primaryContainer.withAlpha(110),
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Icon(
                  Icons.school_outlined,
                  size: 18,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    '平均绩点 GPA',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.primary,
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  gpaText,
                  style: TextStyle(
                    fontSize: 26,
                    height: 1.05,
                    fontWeight: FontWeight.w700,
                    color: colorScheme.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              '全部课程 · Σ(学分×绩点) / Σ学分 · 重修取最高分',
              style: TextStyle(
                fontSize: 11,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            Divider(height: 16, color: colorScheme.outlineVariant),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _buildGradeStatItem(
                    '挂科总数',
                    '$totalFails 门',
                    '全部课程（含重修记录）',
                  ),
                ),
                Container(
                  width: 1,
                  height: 34,
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  color: colorScheme.outlineVariant,
                ),
                Expanded(
                  child: _buildGradeStatItem(
                    '专业课挂科',
                    '$_archiveMajorFailCount 门',
                    '必修课 · 按课程去重',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGradeStatItem(String label, String value, String hint) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 12, color: colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 20,
            height: 1.1,
            fontWeight: FontWeight.w700,
            color: colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          hint,
          maxLines: 2,
          style: TextStyle(
            fontSize: 10,
            height: 1.2,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _buildArchiveSection(
    String title,
    List<_GradeArchive> items,
    Color color,
    bool expanded,
    ValueChanged<bool> onToggle,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => onToggle(!expanded),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                Icon(Icons.folder, color: color, size: 18),
                const SizedBox(width: 6),
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: color,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '(${items.length})',
                  style: TextStyle(
                    fontSize: 13,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  color: colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
        if (expanded)
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text(
                '暂无',
                style: TextStyle(
                  color: colorScheme.onSurfaceVariant,
                  fontSize: 13,
                ),
              ),
            )
          else
            for (final a in items) _buildGradeCard(a, color),
      ],
    );
  }

  List<MapEntry<String, String>> _gradeDetailEntries(_GradeArchive a) => [
    MapEntry('课程名称', a.course.isEmpty ? '未知课程' : a.course),
    MapEntry('成绩', a.grade.isEmpty ? '-' : a.grade),
    MapEntry('学分', a.credit.isEmpty ? '-' : a.credit),
    MapEntry('课程性质', a.courseType.isEmpty ? '-' : a.courseType),
    MapEntry('课程编码', a.code.isEmpty ? '-' : a.code),
    MapEntry('开课学期', a.term.isEmpty ? '-' : a.term),
  ];

  String _gradeSummary(_GradeArchive a) {
    return [
      if (a.credit.isNotEmpty) '学分 ${a.credit}',
      if (a.courseType.isNotEmpty) a.courseType,
      if (a.code.isNotEmpty) '编码 ${a.code}',
      if (a.term.isNotEmpty) '学期 ${a.term}',
    ].join('  ·  ');
  }

  String _gradeCopyText(_GradeArchive a) => _gradeDetailEntries(
    a,
  ).map((entry) => '${entry.key}：${entry.value}').join('\n');

  Future<void> _copyGradeText(
    String label,
    String value, {
    BuildContext? feedbackContext,
  }) async {
    if (widget.preview) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(feedbackContext ?? context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('已复制$label')));
  }

  Future<void> _showGradeDetails(_GradeArchive a, Color accent) async {
    final colorScheme = Theme.of(context).colorScheme;
    final entries = _gradeDetailEntries(a);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: colorScheme.surface,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.82,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        a.course.isEmpty ? '未知课程' : a.course,
                        style: TextStyle(
                          fontSize: 22,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      a.grade.isEmpty ? '-' : a.grade,
                      style: TextStyle(
                        fontSize: 28,
                        height: 1.1,
                        fontWeight: FontWeight.w700,
                        color: a.isFail ? colorScheme.error : accent,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  a.isFail ? '历史补考 / 重修' : '已完成',
                  style: TextStyle(
                    fontSize: 13,
                    color: a.isFail ? colorScheme.error : accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 14),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: Column(
                    children: [
                      for (var index = 0; index < entries.length; index++) ...[
                        ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 2,
                          ),
                          title: Text(
                            entries[index].key,
                            style: TextStyle(
                              fontSize: 13,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: SelectableText(
                              entries[index].value,
                              style: TextStyle(
                                fontSize: 16,
                                height: 1.35,
                                color: colorScheme.onSurface,
                              ),
                            ),
                          ),
                          trailing: widget.preview
                              ? null
                              : IconButton(
                                  tooltip: '复制${entries[index].key}',
                                  icon: const Icon(Icons.copy, size: 19),
                                  onPressed: () => _copyGradeText(
                                    entries[index].key,
                                    entries[index].value,
                                    feedbackContext: sheetContext,
                                  ),
                                ),
                        ),
                        if (index < entries.length - 1)
                          Divider(
                            height: 1,
                            indent: 14,
                            endIndent: 14,
                            color: colorScheme.outlineVariant,
                          ),
                      ],
                    ],
                  ),
                ),
                if (!widget.preview) ...[
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: () => _copyGradeText(
                      '全部成绩信息',
                      _gradeCopyText(a),
                      feedbackContext: sheetContext,
                    ),
                    icon: const Icon(Icons.copy_all),
                    label: const Text('复制全部信息'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 单门课程卡片：第一行显示「课程名称 + 得分」，第二行显示完整摘要。
  /// 手机端摘要会自动换行；点击卡片可以打开更大的可复制详情。
  Widget _buildGradeCard(_GradeArchive a, Color color) {
    final failed = a.isFail;
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: InkWell(
        onTap: () => _showGradeDetails(a, color),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a.course.isEmpty ? '未知课程' : a.course,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.25,
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: double.infinity,
                      height: 18,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _gradeSummary(a).isEmpty
                              ? '暂无课程附加信息'
                              : _gradeSummary(a),
                          maxLines: 1,
                          style: TextStyle(
                            fontSize:
                                MediaQuery.sizeOf(context).shortestSide < 600
                                ? 10
                                : 11,
                            height: 1.2,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                a.grade.isEmpty ? '-' : a.grade,
                style: TextStyle(
                  fontSize: 22,
                  height: 1.1,
                  fontWeight: FontWeight.bold,
                  color: failed ? colorScheme.error : color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 归档后的单门课程（已按五字段合并）。
class _GradeArchive {
  final String course;
  final String credit;
  final String courseType;
  final String code;
  final String term;
  String grade;

  /// 单科绩点原文（`jwxt_client.dart` 的 `cells[8]`，可能是空串或非数字）。
  /// 与 [grade] 配对：始终是「代表成绩」那一条记录的绩点。
  String gpa;
  bool isFail;

  _GradeArchive({
    required this.course,
    required this.credit,
    required this.courseType,
    required this.code,
    required this.term,
    required this.grade,
    required this.gpa,
    required this.isFail,
  });

  /// 转成统计用的纯数据快照。
  /// 本类保持 private（仓库硬约束：拆分不改可见性），跨到单测只用
  /// [GradeStatRecord] 这个 public 类型。
  GradeStatRecord toStatRecord() => GradeStatRecord(
    course: course,
    code: code,
    credit: credit,
    courseType: courseType,
    grade: grade,
    gpa: gpa,
    isFail: isFail,
    term: term,
  );
}

/// 综合判断一门成绩是否"未通过"（用于成绩归档）。
/// 规则（按优先级）：
/// 1) 含"不及格/不合格/未通过/不通过" 等明确失败关键词 → 未通过
/// 2) 含"优秀/良好/中等/合格/及格/通过/优/良" 等合格关键词 → 通过
/// 3) 数字解析成功：>= 60 → 通过；< 60 → 未通过
/// 4) 完全无法识别 → 未通过（保守归入补考/重修）
bool isGradeFail(String gradeText) {
  final t = gradeText.trim();
  if (t.isEmpty) return true;
  if (RegExp(r'(不及格|不合格|未通过|不通过)').hasMatch(t)) return true;
  if (RegExp(r'(优秀|良好|中等|合格|及格|通过|优|良)').hasMatch(t)) return false;
  final score = double.tryParse(t);
  if (score != null) return score < 60;
  return true;
}

// ==================== 成绩统计（文件级纯函数，可单测） ====================
//
// 为什么放在 widget 外面：成绩页原本 0 个测试（历史欠账），而「绩点怎么加权」
// 「什么算专业课」这两条口径最容易被后来的"顺手优化"改坏。抽成文件级纯函数后，
// `test/grades_page_test.dart` 和页面**共用同一份实现**；若把逻辑留在 State 里，
// 单测只能复刻一遍数字，真代码改回旧行为时用例仍然全绿（假绿灯）。
// 没有为此把任何既有私有符号改成 public：`_GradeArchive` 依旧是 private，
// 跨边界只传 [GradeStatRecord]（见其文档）。

/// 统计用的单条成绩快照。
///
/// 字段来源：`jwxt_client.dart:1255-1283` 解析出的 `course / code / credit /
/// gpa(cells[8]) / courseType(cells[13]) / grade / term`；[isFail] 取自归档
/// 合并结果（同一门课**任意一次**未通过即为 true，与 `_archiveGrades` 一致），
/// 不是用 [grade] 现算 —— 因为 [grade] 是"代表成绩"（最高分），重修通过后
/// 它就不是不及格了，但该课程仍属于"历史补考/重修"。
class GradeStatRecord {
  const GradeStatRecord({
    required this.course,
    required this.code,
    required this.credit,
    required this.courseType,
    required this.grade,
    required this.gpa,
    required this.isFail,
    this.term = '',
  });

  /// 从成绩解析结果（`Map<String, String>`）直接构造，[isFail] 用
  /// [isGradeFail] 现算（只适合"单条原始记录"场景，归档合并后的
  /// isFail 语义更强，见类文档）。
  factory GradeStatRecord.fromGradeMap(Map<String, String> grade) {
    final gradeText = (grade['grade'] ?? '').trim();
    return GradeStatRecord(
      course: (grade['course'] ?? '').trim(),
      code: (grade['code'] ?? '').trim(),
      credit: (grade['credit'] ?? '').trim(),
      courseType: (grade['courseType'] ?? '').trim(),
      grade: gradeText,
      gpa: (grade['gpa'] ?? '').trim(),
      isFail: isGradeFail(gradeText),
      term: (grade['term'] ?? '').trim(),
    );
  }

  final String course;
  final String code;
  final String credit;
  final String courseType;
  final String grade;

  /// 单科绩点原文；空串 / 非数字表示该记录没有可用绩点。
  final String gpa;
  final bool isFail;
  final String term;
}

/// 课程身份键：**课程名 + 课程编码**；编码为空时只用课程名。
///
/// 「一门课最多算一次」就靠这个键。为什么键里**不含** term / grade / gpa：
/// 同一门课重修时，课程名和课程编码不变，变的恰好是开课学期、成绩、绩点。
/// 现有 `_archiveGrades` 的五字段键含 `term`，所以跨学期重修会留下**两条**
/// 归档记录；统计层再按本键折叠一次，「重修取最高分那条记录」与
/// 「一门最多算一次」才真正成立。
String gradeCourseIdentity(GradeStatRecord record) {
  final course = record.course.trim();
  final code = record.code.trim();
  if (code.isEmpty) return course;
  return '$course|$code';
}

/// 按课程身份折叠：同一门课的多次记录（各学期 / 重修）合成一条。
///
/// - 代表成绩取「更高」的那条（数字优先，数字比大小；都是文字时已通过的优先）。
/// - [GradeStatRecord.isFail] 取**任意一条未通过**（与 `_archiveGrades` 一致）：
///   重修不过 ⇒ 仍是同一门课、仍算挂科，且只算 1 门。
/// - 学分 / 课程性质 / 学期跟随代表成绩那条（同门课这些字段本就相同，
///   代表成绩那条为空时才回退到另一条）。
/// - 绩点**只取**代表成绩那条：决不把旧记录的绩点配到新成绩上。
List<GradeStatRecord> collapseByCourseIdentity(
  Iterable<GradeStatRecord> records,
) {
  final byIdentity = <String, GradeStatRecord>{};
  for (final record in records) {
    final key = gradeCourseIdentity(record);
    final existing = byIdentity[key];
    byIdentity[key] = existing == null
        ? record
        : _mergeStatRecords(existing, record);
  }
  return byIdentity.values.toList(growable: false);
}

GradeStatRecord _mergeStatRecords(GradeStatRecord a, GradeStatRecord b) {
  final bWins = _isBetterRepresentativeGrade(b, a);
  final better = bWins ? b : a;
  final other = bWins ? a : b;
  return GradeStatRecord(
    course: better.course.isNotEmpty ? better.course : other.course,
    code: better.code.isNotEmpty ? better.code : other.code,
    credit: better.credit.isNotEmpty ? better.credit : other.credit,
    courseType: better.courseType.isNotEmpty
        ? better.courseType
        : other.courseType,
    grade: better.grade.isNotEmpty ? better.grade : other.grade,
    gpa: better.gpa,
    isFail: a.isFail || b.isFail,
    term: better.term,
  );
}

/// [candidate] 是否比 [current] 更适合当"代表成绩"。
bool _isBetterRepresentativeGrade(
  GradeStatRecord candidate,
  GradeStatRecord current,
) {
  final candidateScore = double.tryParse(candidate.grade);
  final currentScore = double.tryParse(current.grade);
  if (candidateScore != null && currentScore != null) {
    return candidateScore > currentScore;
  }
  if (candidateScore != null) return true; // 数字成绩优先于文字评分
  if (currentScore != null) return false;
  if (candidate.grade.isEmpty) return false;
  if (current.grade.isEmpty) return true;
  if (candidate.isFail != current.isFail) return !candidate.isFail;
  return false;
}

/// 括号内文字优先判定：课程性质里**括号内**的文字含「必修」二字即算专业课；
/// `courseType` 无括号时回退为"整个字符串含必修"；两者都不满足则不算。
///
/// 例：`学科基础课（必修）` → 是；`通识必修`（无括号）→ 是；
/// `公共选修` → 否；`专业方向课（选修）` → 否。
bool isMajorCourseByCourseType(String courseType) {
  final text = courseType.trim();
  if (text.isEmpty) return false;
  final bracket = RegExp(r'[（(]([^（()）]*)[)）]').firstMatch(text);
  final scope = bracket == null ? text : (bracket.group(1) ?? '').trim();
  return scope.contains('必修');
}

/// 专业课挂科门数：按课程身份去重（一门最多 1 门），只统计
/// [isMajorCourseByCourseType] 为真的课程。
///
/// 与"全部课程挂科总数"是两个独立指标：本函数**不**包含非专业课，
/// 也不与页面上原有的补考/重修记录数（按归档记录条数）混算。
///
/// 判定顺序是「先按课程身份聚合，再判性质」，取**任一条**记录为准：
/// - 该身份下**任一条**记录的课程性质含「必修」→ 这门课是专业课；
/// - 该身份下**任一条**记录未通过 → 这门课挂过科；
/// - 两个集合的交集大小就是返回值。
///
/// 为什么不是"只看挂科那条记录的性质"：`courseType` 来自 `cells[13]`，
/// 解析器有 `cells.length > 13` 的保护（`jwxt_client.dart:1280`），单元格
/// 少一列就得到空串 —— 只看挂科那条会把真实专业课挂科漏掉，而漏计比多计更难
/// 被发现。同一门课在不同学期被写成不同性质（如一次`通识必修`、一次
/// `公共选修`）时同样走这条规则：**任一条判为必修即算专业课**。
int countMajorCourseFails(Iterable<GradeStatRecord> records) {
  final majorIdentities = <String>{};
  final failedIdentities = <String>{};
  for (final record in records) {
    final key = gradeCourseIdentity(record);
    if (isMajorCourseByCourseType(record.courseType)) {
      majorIdentities.add(key);
    }
    if (record.isFail) {
      failedIdentities.add(key);
    }
  }
  return failedIdentities.where(majorIdentities.contains).length;
}

/// 加权平均绩点：**全部课程** · Σ(学分 × 绩点) / Σ学分。
///
/// 口径（作者已确认）：
/// - 全部课程都计入，**公共选修也计入**，挂科课程同样计入（其绩点一般很低/为 0）。
/// - 重修取最高分那条记录：输入先经 [collapseByCourseIdentity] 按课程身份折叠。
/// - 容错：绩点缺失或非数字（含 `NaN` / `Infinity` / 老缓存没有 `gpa` 键）的
///   记录**整条跳过**，其学分**不计入分母**；学分缺失、非数字或 ≤ 0 的记录
///   同样整条跳过。这样算出来的是"有完整绩点数据的课程"的加权平均，
///   不会被"学分很大但绩点缺失"的课拖成虚低。
/// - 没有任何可计入的记录时返回 `null`（页面显示「—」，绝不显示 NaN）。
double? computeWeightedGpa(Iterable<GradeStatRecord> records) {
  var weighted = 0.0;
  var totalCredits = 0.0;
  for (final record in collapseByCourseIdentity(records)) {
    final gpa = _parseFiniteNumber(record.gpa);
    if (gpa == null) continue;
    final credit = _parseFiniteNumber(record.credit);
    if (credit == null || credit <= 0) continue;
    weighted += credit * gpa;
    totalCredits += credit;
  }
  if (totalCredits <= 0) return null;
  return weighted / totalCredits;
}

double? _parseFiniteNumber(String text) {
  final value = double.tryParse(text.trim());
  if (value == null || value.isNaN || value.isInfinite) return null;
  return value;
}

/// 页面显示用：不可用（`null` / NaN / Infinity）显示「—」，否则两位小数。
String formatGpaText(double? gpa) {
  if (gpa == null || gpa.isNaN || gpa.isInfinite) return '—';
  return gpa.toStringAsFixed(2);
}
