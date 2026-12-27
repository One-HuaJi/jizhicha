import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'academic_calendar.dart';
import 'demo_mode.dart';
import 'preview_data.dart';
import 'teaching_diagnostics.dart';
import 'teaching_evaluation_plan.dart';
import 'teaching_evaluation_sheet.dart';
import 'teaching_login.dart';
import 'teaching_mode_sheet.dart';
import 'teaching_plan_store.dart';
import 'teaching_rubric.dart';
import 'teaching_windows_portal.dart';

final _entry = Uri.https('jpv2-2.mycospxk.com', '/wx/ver4.5.0/index.html', {
  'v': '4.9.0',
}).replace(fragment: ['', 'home', 'homepage', 'main'].join('/'));
const _type = 'com.one.huaji/teaching_evaluation';
bool get _supportsEmbeddedEvaluation =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.windows);

typedef _RosterInfo = ({
  TeachingEvaluationPlan plan,
  String? state,
  bool locked,
  Map<String, String> selected,
  Set<String> lockedRows,
});

TeachingEvaluationPlan? parseTeachingRoster(String? json) =>
    _parseTeachingRosterInfo(json)?.plan;

_RosterInfo? _parseTeachingRosterInfo(String? json) {
  if (json == null || json.length > 256 * 1024) return null;
  Object? data;
  try {
    data = jsonDecode(json);
  } on FormatException {
    return null;
  }
  if (data case {
    'total': int total,
    'excellent': int quota,
    'rows': List<Object?> rows,
  }) {
    if (total < 1 ||
        total > 999 ||
        total != rows.length ||
        quota < 0 ||
        quota > total) {
      return null;
    }
    final state = data['state'];
    if (state is! String? ||
        data['locked'] is! bool? ||
        !const {
          null,
          'editable',
          'partial_locked',
          'filled',
          'locked',
        }.contains(state)) {
      return null;
    }
    final items = <String, TeachingSurvey>{};
    final selected = <String, String>{};
    final lockedRows = <String>{};
    for (final row in rows) {
      if (row case {'teacher': String name, 'course': String title}) {
        final teacher = name.trim();
        final course = title.trim();
        if (teacher.isEmpty ||
            teacher.length > 100 ||
            course.isEmpty ||
            course.length > 240) {
          return null;
        }
        // 平台首屏没有展示问卷编号。只在本次完整名单内使用组合键。
        final fields = [
          course,
          teacher,
        ].map((field) => field.replaceAll(RegExp(r'[\s\u200b]+'), '')).toList();
        if (fields.any((field) => field.isEmpty)) return null;
        final key = jsonEncode(fields);
        if (items.containsKey(key)) return null;
        items[key] = TeachingSurvey(id: key, teacher: teacher, course: course);
        final grade = row['grade'];
        if (grade != null && grade != '') {
          if (grade is! String) return null;
          selected[key] = grade;
        }
        if (row['locked'] is! bool?) return null;
        if (row['locked'] == true) lockedRows.add(key);
      } else {
        return null;
      }
    }
    return (
      plan: TeachingEvaluationPlan(items.values, remainingExcellent: quota),
      state: state,
      locked: data['locked'] == true,
      selected: selected,
      lockedRows: lockedRows,
    );
  }
  return null;
}

Future<void> _openInBrowser(BuildContext context) async {
  try {
    if (await launchUrl(_entry, mode: LaunchMode.externalApplication)) {
      return;
    }
  } on Exception {
    // 与找不到浏览器使用同一条提示。
  }
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('未能打开教学质量管理平台')));
  }
}

class TeachingEvaluationTile extends StatelessWidget {
  const TeachingEvaluationTile({super.key, this.studentId = ''});
  final String studentId;

  @override
  Widget build(BuildContext context) {
    final demo = DemoMode.of(context);
    final browserOnly = !demo && defaultTargetPlatform == TargetPlatform.linux;
    return ListTile(
      leading: const Icon(Icons.rate_review_outlined),
      title: const Text('教学评价'),
      subtitle: Text(
        browserOnly
            ? '在浏览器打开，自主填写。「我帮你填」暂仅支持 Android / Windows。'
            : '湖南科技学院 · 教学质量管理平台',
      ),
      trailing: const SizedBox.square(
        dimension: 48,
        child: Icon(Icons.chevron_right),
      ),
      onTap: () async {
        if (demo) {
          final courses = {
            for (final row in PreviewData.courses)
              row['name']!: row['teacher']!,
          };
          final plan = TeachingEvaluationPlan(
            courses.entries.map(
              (e) => TeachingSurvey(id: e.key, teacher: e.value, course: e.key),
            ),
            remainingExcellent: 3,
          );
          unawaited(showTeachingEvaluationSheet(context, plan));
        } else if (_supportsEmbeddedEvaluation) {
          final mode = await chooseTeachingMode(context);
          if (mode == null || !context.mounted) return;
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  TeachingEvaluationPage(studentId: studentId, mode: mode),
            ),
          );
        } else {
          unawaited(_openInBrowser(context));
        }
      },
    );
  }
}

class TeachingEvaluationPage extends StatefulWidget {
  const TeachingEvaluationPage({
    super.key,
    this.studentId = '',
    required this.mode,
  });
  final TeachingMode mode;
  final String studentId;

  @override
  State<TeachingEvaluationPage> createState() => _TeachingEvaluationPageState();
}

enum _Screen {
  connecting,
  login,
  selecting,
  reviewing,
  running,
  submitting,
  paused,
  notice,
  completed,
  platform,
}

class _TeachingEvaluationPageState extends State<TeachingEvaluationPage>
    with WidgetsBindingObserver {
  MethodChannel? _channel;
  ModalRoute<String>? _gradeDialog;
  Timer? _timer, _next;
  int _generation = 0, _rev = 0;
  bool _loading = true, _leaving = false, _writing = false, _stopping = false;
  bool _foreground = true, _surveyOpened = false, _started = false;
  bool _webReleased = false, _hasSessionHint = false;
  DateTime? _sliderPassedAt;
  Future<String?>? _preparingLogin;
  bool _gradeLocked = false;
  DateTime? _appliedAt;
  TeachingEvaluationPlan? _pendingGrades;
  final _delays = <Timer, Completer<void>>{};
  Future<void> _delay(Duration duration) {
    final pending = Completer<void>();
    late final Timer timer;
    timer = Timer(duration, () {
      _delays.remove(timer);
      pending.complete();
    });
    _delays[timer] = pending;
    return pending.future;
  }

  bool _gradeUncertain = false, _submissionPending = false;
  bool _seenStage = false;
  bool _allowLearnedGrade = false;
  int _transitionAttempts = 0;
  String? _actionLabel;
  final _uncertainCourses = <String>{};
  String _stage = 'home';
  String? _error, _hint, _noticeStep;
  VoidCallback? _retry;
  bool _waitingRubric = false;
  bool _webActive = true;
  _Screen _current = _Screen.connecting;
  _Screen get _screen => _current;

  set _screen(_Screen value) {
    _current = value;
    unawaited(_syncWeb());
  }

  Future<void> _syncWeb() async {
    final channel = _channel;
    if (!_assisted || channel == null) return;

    final active =
        _foreground &&
        _screen != _Screen.selecting &&
        _screen != _Screen.paused;

    if (active == _webActive) return;
    _webActive = active;

    try {
      await channel.invokeMethod<void>('setActive', active);
    } on Exception {
      if (_channel == channel && _webActive == active) {
        _webActive = !active;
      }
    }
  }

  int _count = 0, _total = 0, _seed = 0;
  String? _pausedStage, _pausedCourse, _currentCourse;
  String? _courseLabel;
  TeachingEvaluationPlan? _plan, _lastPlan, _pendingLockedPlan;
  int? _lastSeed;
  Map<String, String> _selected = const {};
  Set<String> _lockedRows = const {};
  final _filled = <String>{};
  final _returned = <String>{};
  bool get _assisted => widget.mode == TeachingMode.assisted;
  bool get _platform => !_assisted || _screen == _Screen.platform;
  late final _log = TeachingDiagnostics(
    studentId: widget.studentId,
    enabled: _assisted && teachingDiagnosticsEnabled,
  );
  // 内存方案和持久化快照绑定同一学期；跨学期后旧页面不能继续填写。
  late final _term = AcademicCalendar.latestAvailableTerm;
  late Future<TeachingPlanStore?> _store = TeachingPlanStore.forSession(
    studentId: widget.studentId,
    term: _term,
  );

  bool _active(int rev) {
    if (!mounted ||
        _channel == null ||
        rev != _rev ||
        !_foreground ||
        _leaving ||
        _error != null) {
      return false;
    }
    if (_lastPlan != null &&
        _appliedAt != null &&
        _stage == 'rubric' &&
        (DateTime.now().isBefore(_appliedAt!) ||
            DateTime.now().difference(_appliedAt!) >=
                const Duration(days: 3))) {
      _started = false;
      _notice('评分方案已过期，请重新打开教学评价', retry: false);
      return false;
    }
    if ((_stage == 'grades' || _stage == 'rubric') &&
        _term != AcademicCalendar.latestAvailableTerm) {
      _notice('学期已切换，请重新打开教学评价', retry: false);
      return false;
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    if (!_supportsEmbeddedEvaluation) return;
    WidgetsBinding.instance.addObserver(this);
    _log.record('opened');
    if (_assisted && widget.studentId.trim().isNotEmpty) {
      unawaited(
        hasTeachingSessionHint(widget.studentId).then((hint) {
          if (mounted) _hasSessionHint = hint;
        }),
      );
    }
    _watchLoading();
  }

  void _watchLoading() {
    _timer?.cancel();
    _timer = Timer(
      const Duration(seconds: 30),
      () => _fail('平台加载超时', 'web_timeout'),
    );
  }

  void _detach() {
    for (final entry in _delays.entries) {
      entry.key.cancel();
      entry.value.complete();
    }
    _delays.clear();
    _pendingGrades = null;
    _timer?.cancel();
    _next?.cancel();
    _preparingLogin = null;
    final channel = _channel;
    _channel = null;
    channel?.setMethodCallHandler(null);
    if (channel != null && !_webReleased) {
      _webReleased = true;
      unawaited(
        channel.invokeMethod<bool>('destroyWeb').catchError((_) => false),
      );
    }
    _webActive = true;
    _generation++;
    _rev++;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _log.record('closed');
    _detach();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_assisted) return;
    _foreground = state == AppLifecycleState.resumed;
    unawaited(_syncWeb());
    if (_loading) {
      _timer?.cancel();
      if (_foreground) _watchLoading();
    }
    if (!_foreground && _writing) {
      unawaited(_pause());
    } else if (_screen == _Screen.connecting) {
      _next?.cancel();
      _rev++;
      if (_foreground) _schedule();
    }
  }

  // 页面被销毁、登录过期或应用被挂起，并不意味着平台没有收到提交。
  void _markPendingUncertain() {
    if (!_submissionPending) return;
    if (_pendingGrades != null) {
      _gradeUncertain = true;
      _log.record('grades_unknown');
    } else if (_currentCourse != null) {
      _uncertainCourses.add(_currentCourse!);
      _log.record('course_unknown');
    }
    _submissionPending = false;
    _pendingGrades = null;
  }

  void _fail(String message, [String event = 'web_failed']) {
    if (!mounted) return;
    _markPendingUncertain();
    _dismissGradeDialog();
    _log.record(event);
    _detach();
    setState(() {
      _loading = _started = _surveyOpened = _writing = _stopping = false;
      _waitingRubric = false;
      _seenStage = false;
      _transitionAttempts = 0;
      _currentCourse = _pausedCourse = _pausedStage = null;
      _stage = 'home';
      _lastPlan = _plan = _pendingLockedPlan = null;
      _allowLearnedGrade = _gradeLocked = false;
      _screen = _Screen.connecting;
      _hint = null;
      _error = message;
    });
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 3)),
      );
  }

  // 保留同一个活动网页和路由监听，只有用户明确选择「查看平台页面」才交出界面。
  void _notice(
    String hint, {
    bool retry = true,
    String? step,
    VoidCallback? onRetry,
    String? actionLabel,
  }) {
    if (!mounted) return;
    _next?.cancel();
    setState(() {
      _rev++;
      _writing = false;
      _screen = _Screen.notice;
      _retry = retry
          ? onRetry ?? (_stage == 'rubric' ? _fillScore : _schedule)
          : null;
      _hint = hint;
      _noticeStep = step;
      _actionLabel = actionLabel;
    });
  }

  void _reveal() {
    if (!mounted || _writing || _stopping) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _next?.cancel();
    setState(() {
      _rev++;
      // 主动接管网页后，不允许沿用一次旧授权开始下一门自动提交。
      _started = _waitingRubric = false;
      _pendingLockedPlan = null;
      if (_screen == _Screen.paused) _hint = '请核对平台已填内容';
      _screen = _Screen.platform;
    });
  }

  // 未知弹窗或无进展时直接交回当前网页。诊断只显示脱敏路由和短标签，不进日志。
  void _handoff(String reason) {
    if (!mounted || !_foreground || _stopping) return;
    _markPendingUncertain();
    _writing = false;
    _hint = '$reason · $_stage';
    _reveal();
    final rev = _rev;
    unawaited(() async {
      try {
        final info = await _channel
            ?.invokeMapMethod<String, dynamic>('pageInfo')
            .timeout(const Duration(seconds: 2));
        if (!mounted || rev != _rev || !_platform || _hint == null) return;
        final path = info?['route'];
        final route =
            path is String &&
                RegExp(r'^/[a-zA-Z/-]+…?$').hasMatch(path) &&
                path.length <= 48
            ? path
            : _stage;
        String label(String key, String fallback) {
          final value = info?[key];
          return value is String &&
                  RegExp(
                    r'^[\u3400-\u9fffA-Za-z！!？?（）()·、]{1,76}$',
                  ).hasMatch(value)
              ? value
              : fallback;
        }

        setState(() {
          _hint =
              '$reason · $route\n弹窗：${label('title', '未识别')} · 按钮：${label('buttons', '无')}';
        });
      } on Exception {
        // 诊断失败也不重新遮盖页面或重新提交。
      }
    }());
  }

  void _schedule({bool nextCourse = false}) {
    if (!_assisted || _loading || _channel == null || _error != null) {
      return;
    }
    _next?.cancel();
    final rev = ++_rev;
    setState(() {
      _writing = false;
      _hint = null;
      _screen = _Screen.connecting;
    });
    if (!_foreground) return;
    // 只允许自动重试只读探测；点击和写入必须得到明确的页面状态。
    final delay = _waitingRubric
        ? 650
        : nextCourse
        ? 300
        : (_stage == 'home' ? 400 : 70);
    _next = Timer(Duration(milliseconds: delay), () {
      if (!_active(rev)) return;
      switch (_stage) {
        case 'other':
          _notice('请查看平台提示', retry: false);
        case 'login':
          unawaited(_prepare(rev));
        case 'home':
          unawaited(_find(rev));
        case 'grades':
          unawaited(_choose(rev));
        case 'rubric':
          unawaited(_score(rev, automatic: true));
      }
    });
  }

  void _enterStage(String stage) {
    if (!_assisted ||
        !const {'home', 'login', 'grades', 'rubric', 'other'}.contains(stage)) {
      return;
    }
    final firstStage = !_seenStage;
    _seenStage = true;
    if (stage == 'login' && _sliderPassedAt != null) {
      if (DateTime.now().difference(_sliderPassedAt!) <
          const Duration(milliseconds: 3500)) {
        return;
      }
      _sliderPassedAt = null;
    }
    if (stage == _stage &&
        !firstStage &&
        (_writing ||
            (stage == 'rubric' &&
                _currentCourse != null &&
                (_screen == _Screen.notice ||
                    _screen == _Screen.reviewing ||
                    _screen == _Screen.selecting)) ||
            stage == 'login' ||
            stage == 'home' ||
            stage == 'grades')) {
      return;
    }
    // 查找待评课程也用 submitting 面板，但不是提交。列表跳到等级页时必须
    // 使旧轮询失效并调度 roster；只有真实提交才需保留尚未返回的回执。
    if (_screen == _Screen.submitting &&
        _submissionPending &&
        stage != 'login') {
      _stage = stage;
      return;
    }
    // 用户接管答卷后，即使手动切换到了其他课程或等级页也不再自动点击。
    // 登录验证是例外：离开登录页后可回到原生助手，不能沿用旧评分授权。
    final manual = _screen == _Screen.platform && _stage != 'login';
    _dismissGradeDialog();
    _next?.cancel();
    _rev++;
    if (stage == 'grades' && _stage != 'grades') _transitionAttempts = 0;
    _stage = stage;
    if (stage != 'grades') _waitingRubric = false;
    if (stage != 'rubric') _pendingLockedPlan = null;
    if (stage != 'login') _preparingLogin = null;
    if (stage == 'rubric' &&
        _submissionPending &&
        _pendingGrades != null &&
        _foreground &&
        _term == AcademicCalendar.latestAvailableTerm) {
      final plan = _pendingGrades!;
      _pendingGrades = null;
      unawaited(_rememberGrades(plan));
      _submissionPending = false;
      _gradeUncertain = false;
    } else if (stage != 'grades') {
      _markPendingUncertain();
    }
    if (stage != 'grades') _pendingGrades = null;
    if (stage == 'home' || stage == 'other') {
      _started = _allowLearnedGrade = false;
    }
    if (stage == 'login') {
      _preparingLogin = null;
      _gradeLocked = _allowLearnedGrade = false;
      _transitionAttempts = 0;
      _started = _surveyOpened = _submissionPending = false;
      _lastPlan = _plan = null;
      _lastSeed = null;
      _currentCourse = null;
      _selected = const {};
      _lockedRows = const {};
      // 若用户转到手动登录而未明确提供平台账号，不复用上一人的评分。
      _store = TeachingPlanStore.forSession(
        studentId: widget.studentId,
        term: _term,
        platformAccount: '',
      );
      _hasSessionHint = false;
      if (widget.studentId.trim().isNotEmpty) {
        unawaited(saveTeachingSessionHint(widget.studentId, active: false));
      }
    } else if (stage == 'home' || stage == 'grades' || stage == 'rubric') {
      if (stage == 'home' && _hasSessionHint) _log.record('session_reused');
      _hasSessionHint = true;
      if (widget.studentId.trim().isNotEmpty) {
        unawaited(saveTeachingSessionHint(widget.studentId, active: true));
      }
    }
    if (_screen == _Screen.completed) return;
    if (manual || _screen == _Screen.paused) {
      setState(() {
        _writing = _stopping = false;
      });
      return;
    }
    if (!_loading) _schedule();
  }

  Future<String?> _prepareSchool() async {
    try {
      return await _channel!
          .invokeMethod<String>('prepareSchool')
          .timeout(const Duration(seconds: 9));
    } on Exception {
      return null;
    }
  }

  Future<void> _prepare(int rev) async {
    // 重复就绪/短暂切后台共用同一次准备；只有最新一轮可以更新页面。
    final request = _preparingLogin ??= _prepareSchool();
    final code = await request;
    if (identical(request, _preparingLogin)) _preparingLogin = null;
    if (!_active(rev) || _stage != 'login') return;
    _log.record(code == 'ready' ? 'school_ready' : 'school_manual');
    if (code == 'ready') {
      setState(() => _screen = _Screen.login);
    } else {
      _notice('请在平台选择湖南科技学院并登录');
    }
  }

  Future<({String status, int attempts})> completeSlider({
    int maxRetries = 3,
    int durationMs = 650,
    int timeoutMs = 8000,
  }) async {
    final channel = _channel;
    if (channel == null || !mounted || _stage != 'login') {
      return (status: 'page', attempts: 0);
    }
    try {
      final res = await channel
          .invokeMapMethod<String, dynamic>('completeSlider', {
            'maxRetries': maxRetries,
            'durationMs': durationMs,
            'timeoutMs': timeoutMs,
          })
          .timeout(Duration(milliseconds: timeoutMs + 1500));
      final status = res?['status'];
      final attempts = res?['attempts'];
      return (
        status: status is String ? status : 'timeout',
        attempts: attempts is int ? attempts : 0,
      );
    } on Exception {
      return (status: 'timeout', attempts: 0);
    }
  }

  Future<String> submitLogin() async {
    final channel = _channel;
    if (channel == null || !mounted || _stage != 'login') return 'page';
    try {
      final res = await channel
          .invokeMapMethod<String, dynamic>('submitLogin')
          .timeout(const Duration(seconds: 5));
      final status = res?['status'];
      return status is String ? status : 'page';
    } on Exception {
      return 'page';
    }
  }

  Future<String?> _fillLogin(String username, String password) async {
    final rev = _rev;
    if (!_active(rev) || _stage != 'login' || _screen != _Screen.login) {
      return '登录页面已切换';
    }
    String? code;
    try {
      code = await _channel!
          .invokeMethod<String>('fillLogin', {
            'username': username,
            'password': password,
          })
          .timeout(const Duration(seconds: 10));
    } on Exception {
      code = null;
    }
    if (!_active(rev)) return '页面已切换，请重试';
    final (event, hint) = switch (code) {
      'filled' => ('login_filled', null),
      'school' => ('login_school', '请先选择湖南科技学院'),
      'fields' => ('login_fields', '请切换到账号密码登录'),
      'page' => ('login_page', '请在平台完成登录'),
      _ => ('login_failed', '未能填入账号，请重试'),
    };
    _log.record(event);
    if (code == 'filled') {
      _store = TeachingPlanStore.forSession(
        studentId: widget.studentId,
        term: _term,
        platformAccount: username,
      );
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() {
        _hint = '正在验证登录';
        _screen = _Screen.connecting;
      });
      final slider = await completeSlider();
      if (!_active(rev)) return null;
      if (slider.status != 'passed' && slider.status != 'missing') {
        _log.record('slider_manual', count: slider.attempts);
        if (defaultTargetPlatform == TargetPlatform.windows &&
            slider.status == 'manual') {
          _hint = '请在平台手动拖动滑块并登录，登录后将自动返回助手';
          _reveal();
          return null;
        }
        _notice('请在平台完成滑块验证并登录', retry: false);
        return null;
      }
      if (slider.status == 'passed') {
        _log.record('slider_passed', count: slider.attempts);
      }
      final status = await submitLogin();
      if (!_active(rev)) return null;
      if (status == 'left_login' || status == 'submitted') {
        _sliderPassedAt = DateTime.now();
        // 等待实际路由通知，不能在旧登录页再次准备账号或重发登录。
        _next = Timer(const Duration(seconds: 8), () {
          if (_active(rev) && _stage == 'login') {
            _notice('请在平台查看登录结果', retry: false);
          }
        });
      } else {
        final message = switch (status) {
          'blocked' => '请在平台完成验证并登录',
          'disabled' => '登录按钮暂不可用，请核对信息后登录',
          'missing' => '未找到登录按钮，请在平台手动登录',
          _ => '请在平台查看登录结果',
        };
        _notice(message, retry: false);
      }
    } else if (code == 'school' || code == 'fields' || code == 'page') {
      _notice(hint!, retry: false);
      return null;
    }
    return hint;
  }

  Future<void> _find(int rev) async {
    if (_surveyOpened || _started) {
      _notice('请在平台打开待评价的课程', retry: false);
      return;
    }
    try {
      for (var i = 0; i < 7 && _active(rev); i++) {
        final code = await _channel!
            .invokeMethod<String>('findSurvey')
            .timeout(const Duration(seconds: 4));
        if (!_active(rev)) return;
        if (code == 'opened') {
          _surveyOpened = true;
          _log.record('survey_opened');
          _next = Timer(const Duration(seconds: 2), () {
            if (_active(rev)) _notice('请查看平台提示', retry: false);
          });
          return;
        }
        if (code != 'wait') break;
        await _delay(const Duration(milliseconds: 450));
      }
    } on Exception {
      /* 由本人选择问卷。 */
    }
    if (_active(rev)) _notice('请在平台打开期末评价', retry: false);
  }

  Future<void> _attach(int id, int generation) async {
    if (!mounted || generation != _generation) return;
    final channel = _channel = MethodChannel('$_type/$id');
    channel.setMethodCallHandler((call) async {
      if (!mounted || channel != _channel) return;
      switch (call.method) {
        case 'sharedSession':
          // 旧 WebView 的默认分区可能属于其他平台账号；除非再次明确登录，
          // 不加载或保存当前学号的草稿、已确认方案及评语。
          if (_assisted && call.arguments == true) {
            _store = Future.value(null);
          }
        case 'ready':
          _timer?.cancel();
          final first = _loading;
          setState(() => _loading = false);
          if (first) {
            _log.record('web_ready');
            // 会话标记并不代表已登录；以当前平台路由为准。
            _schedule();
          }
        case 'stage':
          if (call.arguments case final String stage) _enterStage(stage);
        case 'dialogRegion':
          if (_assisted &&
              (_stage == 'grades' || _stage == 'rubric') &&
              call.arguments is int &&
              (call.arguments as int) >= 1 &&
              (call.arguments as int) <= 9) {
            _log.record('dialog_$_stage', count: call.arguments as int);
          }
        case 'progress':
          if (!_assisted || !_writing) return;
          if (call.arguments case {
            'kind': String kind,
            'count': int count,
            'total': int total,
          }) {
            if (kind == _stage &&
                total == _total &&
                count > _count &&
                count <= total) {
              setState(() => _count = count);
            }
          }
        case 'blocked':
          _log.record('web_blocked');
          _message('请在浏览器中打开其他站点');
        case 'failed':
          _fail('教学质量管理平台未能打开');
      }
    });
    try {
      final opened = await channel.invokeMethod<bool>(
        'open',
        _entry.toString(),
      );
      if (channel == _channel && opened == true) unawaited(_syncWeb());
      if (channel == _channel && opened != true) {
        _fail(
          defaultTargetPlatform == TargetPlatform.windows
              ? '无法启动内嵌页面，请检查 Microsoft Edge WebView2 Runtime'
              : '请更新 Android 系统 WebView',
          'web_unsupported',
        );
      }
    } on Exception {
      if (channel == _channel) _fail('教学质量管理平台未能打开');
    }
  }

  void _begin(int total, {int count = 0}) {
    setState(() {
      _writing = true;
      _hint = null;
      _count = count;
      _total = total;
      _screen = _Screen.running;
    });
  }

  Future<void> _pause() async {
    if (!_writing || _stopping || !mounted) return;
    final rev = ++_rev;
    _next?.cancel();
    setState(() {
      _stopping = true;
      _markPendingUncertain();
      _pausedStage = _stage;
      _pausedCourse = _currentCourse;
      _writing = false;
      _screen = _Screen.paused;
    });
    _log.record('work_paused', count: _count);
    bool stopped = false;
    try {
      stopped =
          await _channel
              ?.invokeMethod<bool>('cancelWork')
              .timeout(const Duration(seconds: 3)) ==
          true;
    } on Exception {
      /* 不能安全恢复时重建页面。 */
    }
    if (!mounted || rev != _rev) return;
    setState(() => _stopping = false);
    if (!stopped) _fail('操作已中断，请重新打开平台核对');
  }

  void _resume() {
    if (_stopping || _screen != _Screen.paused || !_foreground) return;
    _log.record('work_resumed');
    setState(() => _screen = _Screen.connecting);
    if (_uncertainCourses.contains(_pausedCourse)) {
      _notice('提交时已暂停，请先核对平台结果，未重复提交', retry: false);
      return;
    }
    if (_stage != _pausedStage) {
      if (_pausedStage == 'grades' &&
          _stage == 'rubric' &&
          _started &&
          !_gradeUncertain) {
        _schedule();
        return;
      }
      _started = false;
      _notice('页面已切换，请先核对当前问卷');
      return;
    }
    if (_stage == 'grades' && _plan != null) {
      // 即使暂停发生在确认途中也允许重读。未锁定时 _gradeUncertain
      // 会拦截重放；只有整份已锁定名单与原方案匹配才能继续。
      unawaited(_choose(++_rev, resume: true));
    } else if (_stage == 'rubric') {
      if (_pausedCourse == null || _filled.contains(_pausedCourse)) {
        _transitionAttempts = 0;
        unawaited(_advanceAfterSubmit(++_rev));
      } else {
        unawaited(
          _score(++_rev, automatic: false, resumeCourse: _pausedCourse),
        );
      }
    } else {
      _schedule();
    }
  }

  Future<void> _back() async {
    if (_leaving || _stopping || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (_writing) {
      await _pause();
      return;
    }
    _leaving = true;
    try {
      if (_platform &&
          await _channel
                  ?.invokeMethod<bool>('back')
                  .timeout(const Duration(seconds: 1)) ==
              true) {
        return;
      }
      if (_screen == _Screen.selecting && _plan != null) {
        final current = _plan!;
        await (await _store)
            ?.save(current, seed: _seed)
            .timeout(const Duration(seconds: 5));
      }
    } on Exception {
      if (mounted && _screen == _Screen.selecting) {
        _message('保存未完成，请重试');
        return;
      }
    } finally {
      _leaving = false;
    }
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

  Map<String, dynamic>? _readMap(String? raw, {int limit = 262144}) {
    if (raw == null || raw.length > limit) return null;
    try {
      final value = jsonDecode(raw);
      return value is Map<String, dynamic> ? value : null;
    } on FormatException {
      return null;
    }
  }

  bool _matchesCompleted(Map<String, dynamic> data) {
    final approved = _pendingLockedPlan ?? _lastPlan;
    if (approved == null) return _allowLearnedGrade;
    if (data['total'] != approved.pending.length) return false;
    if (data['rows'] == null) return _pendingLockedPlan == null;
    final actual = _parseTeachingRosterInfo(jsonEncode(data));
    if (actual == null ||
        actual.plan.remainingExcellent != approved.excellentCount) {
      return false;
    }
    final expected = {for (final row in approved.pending) row.id: row};
    return actual.plan.pending.every(
      (row) =>
          expected[row.id]?.course == row.course &&
          expected[row.id]?.teacher == row.teacher &&
          actual.selected[row.id] ==
              (approved.scoreFor(row.id) == 89 ? '良好' : '优秀'),
    );
  }

  void _waitForCourses() {
    _waitingRubric = true;
    _schedule();
  }

  // 同一轮兼容首次进入和提交后留在原页。倒计时、动画和列表切换都可能
  // 跨多次注入；已点过「去答题」后仍只读探测，真正换页由 stage 接管。
  Future<void> _choose(int rev, {bool resume = false}) async {
    if (!_active(rev) || _stage != 'grades') return;
    _log.record('read_start');
    try {
      final until = DateTime.now().add(const Duration(seconds: 16));
      var opening = false;
      Map<String, dynamic>? snapshot;
      _RosterInfo? roster;
      for (var attempt = 0; attempt <= 40; attempt++) {
        if (attempt > 0) {
          await _delay(const Duration(milliseconds: 400));
          if (DateTime.now().isAfter(until)) break;
        }
        if (!_active(rev)) return;
        final raw = await _channel!
            .invokeMethod<String>('roster')
            .timeout(const Duration(seconds: 5));
        if (!_active(rev)) return;
        snapshot = _readMap(raw);
        if (snapshot?['error'] == 'dialog') {
          _handoff('等级页有未识别的弹窗');
          return;
        }
        if (snapshot?['error'] == 'challenge') {
          _notice('请先在平台完成验证');
          return;
        }
        if (snapshot?['waiting'] == 'entering_rubric') opening = true;
        if (opening ||
            snapshot?['waiting'] != null ||
            snapshot?['listing'] == true) {
          continue;
        }
        if (snapshot != null &&
            snapshot['completed'] == true &&
            snapshot['state'] == 'locked' &&
            snapshot['locked'] == true &&
            snapshot['total'] is int &&
            (snapshot['total'] as int) > 0 &&
            (snapshot['total'] as int) <= 999 &&
            (_waitingRubric || snapshot['rows'] == null)) {
          // 仅展示已完成人数时没有可审阅的名单，直接进入答题页。
          // 导航不授予写入许可，未确认过方案仍由 _score 在首次写入前确认。
          if ((_started || _pendingLockedPlan != null) &&
              !_matchesCompleted(snapshot)) {
            _started = _waitingRubric = false;
            _pendingLockedPlan = null;
            _notice('已锁定的课程或等级有变化，请核对平台名单', retry: false);
            return;
          }
          if (!_waitingRubric) {
            _log.record('grades_completed');
            setState(() => _waitingRubric = true);
          }
          snapshot = _readMap(
            await _channel!
                .invokeMethod<String>('roster', {'advance': true})
                .timeout(const Duration(seconds: 3)),
          );
          if (!_active(rev)) return;
          if (snapshot?['error'] == 'dialog') {
            _handoff('等级页有未识别的弹窗');
            return;
          }
          if (snapshot?['error'] == 'challenge') {
            _notice('请先在平台完成验证');
            return;
          }
          opening =
              snapshot?['waiting'] == 'entering_rubric' ||
              snapshot?['listing'] == true;
          if (opening) _log.record('grades_opening');
          continue;
        }
        // 已确认提交后不能将尚未卸载的旧名单再次交给确认/填写流程。
        if (_waitingRubric) continue;
        roster = _parseTeachingRosterInfo(raw);
        if (roster != null) break;
      }
      if (!_active(rev)) return;
      if (roster == null) {
        if (snapshot?['waiting'] != null ||
            snapshot?['listing'] == true ||
            opening ||
            _waitingRubric) {
          _log.record('read_timeout');
          _handoff(switch (snapshot?['waiting']) {
            'notice' => '平台提示尚未关闭',
            'hidden' => '平台页面暂不可见',
            _ =>
              opening || _waitingRubric || snapshot?['listing'] == true
                  ? '暂未进入课程列表'
                  : '平台仍在加载',
          });
          return;
        }
        if (snapshot != null && snapshot['error'] is String) {
          _log.rosterFailure(snapshot);
        } else {
          _log.record('read_invalid');
        }
        _handoff('名单读取超时');
        return;
      }
      final draft = roster.plan;
      final selected = roster.selected;
      final lockedRows = roster.lockedRows;
      final complete = selected.length == draft.pending.length;
      final locked =
          roster.state == 'locked' ||
          roster.locked ||
          lockedRows.length == draft.pending.length;
      if (selected.values.any((grade) => grade != '优秀' && grade != '良好')) {
        _notice('已有其他等级，请先核对平台名单');
        return;
      }
      const editable = {null, 'editable', 'partial_locked'};
      if (!complete &&
          (locked ||
              !editable.contains(roster.state) ||
              !lockedRows.every(selected.containsKey))) {
        _notice('等级未选完且无法修改，请核对平台名单');
        return;
      }
      _log.record(
        'read_ok',
        count: draft.pending.length,
        quota: draft.remainingExcellent,
      );
      final seed = await (await _store)
          ?.restore(draft)
          .timeout(const Duration(seconds: 5));
      if (!_active(rev)) return;
      _prepareFeedback(draft);
      if (seed != null) {
        _log.record(
          'plan_restored',
          count: draft.excellentCount,
          quota: draft.remainingExcellent,
        );
      }
      final restored = <String, int>{
        for (final row in draft.pending)
          if (draft.scoreFor(row.id) != 89) row.id: draft.scoreFor(row.id),
      };
      if (selected.isNotEmpty) {
        for (final row in draft.pending) {
          draft.setExcellent(row.id, false);
        }
        for (final item in selected.entries.where((e) => e.value == '优秀')) {
          if (!draft.setExcellent(
            item.key,
            true,
            score: restored[item.key] ?? 100,
          )) {
            _notice('已选人数与名额不符，请核对平台名单');
            return;
          }
        }
        for (final item in restored.entries) {
          if (!selected.containsKey(item.key) && draft.canSelectExcellent) {
            draft.setExcellent(item.key, true, score: item.value);
          }
        }
      }
      if (complete && draft.availableExcellent != 0) {
        _notice('已选人数与名额不符，请核对平台名单');
        return;
      }
      final previous = _plan;
      final old = {
        for (final r in previous?.pending ?? const <TeachingSurvey>[]) r.id: r,
      };
      final same =
          (resume || complete) &&
          previous != null &&
          previous.remainingExcellent == draft.remainingExcellent &&
          (!resume ||
              (_selected.entries.every((e) => selected[e.key] == e.value) &&
                  lockedRows.containsAll(_lockedRows))) &&
          old.length == draft.pending.length &&
          draft.pending.every(
            (r) =>
                old[r.id]?.course == r.course &&
                old[r.id]?.teacher == r.teacher,
          ) &&
          selected.entries.every(
            (e) => (previous.scoreFor(e.key) == 89 ? '良好' : '优秀') == e.value,
          );
      if (resume && complete && !locked && !same) {
        _notice('名单或已选项发生变化，请重新核对');
        return;
      }
      _gradeLocked = locked;
      _selected = selected;
      _lockedRows = lockedRows;
      if (!same) {
        _plan = draft;
        _seed = seed ?? Random.secure().nextInt(1 << 31);
      }
      if (complete) {
        _log.record(
          locked ? 'verify_ok' : 'grades_done',
          count: selected.length,
          quota: draft.excellentCount,
        );
        if (locked && (_started || resume) && same) {
          _gradeUncertain = false;
          await _rememberGrades(_plan!);
          if (_active(rev)) _waitForCourses();
          return;
        }
        if (snapshot?['completed'] == true &&
            roster.state == 'locked' &&
            roster.locked) {
          // 明确的完成页可先去答题。保留完整锁定名单，在第一份可填写的
          // 课程匹配后再审核；只有本次明确确认后才能成为已应用的方案。
          _started = false;
          _pendingLockedPlan = _plan;
          _log.record('grades_completed');
          _waitForCourses();
          return;
        }
        if (!locked && _gradeUncertain) {
          _notice('等级提交结果待核对，未重复提交', retry: false);
          return;
        }
      }
      if (_gradeUncertain && !locked) {
        _notice('请先核对上次等级提交结果', retry: false);
        return;
      }
      _started = false;
      if (resume && !same) {
        setState(() {
          _screen = _Screen.selecting;
          _hint = '名单或已选项发生变化，请重新核对';
        });
        return;
      }
      if (!same) {
        // 保留平台已选项和兼容的草稿，按名单顺序补足优秀，其余默认良好（89 分）。
        for (final row in draft.pending) {
          if (!draft.canSelectExcellent) break;
          if (!selected.containsKey(row.id) && draft.scoreFor(row.id) == 89) {
            draft.setExcellent(row.id, true);
          }
        }
      }
      final error = await _reviewGrades(resume: resume && same);
      if (error != null && _active(rev)) _notice(error);
    } on TimeoutException {
      if (_active(rev)) _handoff('读取名单超时');
    } on Exception {
      _log.record('read_failed');
      if (_active(rev)) _notice('请核对平台名单后重试');
    }
  }

  // 旧版的占位符不满足期末问卷 30 字要求。仅替换默认值，保留逐课编辑内容。
  void _prepareFeedback(TeachingEvaluationPlan plan) {
    plan.updateDefaults(
      comment: plan.defaultComment == '-'
          ? '课程重点安排有助于理解所学内容，建议结合更多实际案例，并在课后提供针对性的练习与反馈。'
          : null,
      fullScoreReason: plan.defaultFullScoreReason == '该教师尽职尽责，完全符合满分'
          ? '课程目标明确，重点内容讲解有条理，课堂练习与课程目标相符，便于理解和巩固知识。'
          : null,
    );
  }

  void _dismissGradeDialog() {
    final dialog = _gradeDialog;
    if (dialog != null && dialog.isActive) {
      dialog.navigator?.removeRoute(dialog);
    }
    _gradeDialog = null;
  }

  Future<String?> _reviewGrades({bool resume = false}) async {
    final plan = _plan;
    final rev = _rev;
    final stage = _stage;
    final onRubric =
        stage == 'rubric' && _gradeLocked && plan == _pendingLockedPlan;
    if (!_active(rev) ||
        (stage != 'grades' && !onRubric) ||
        _writing ||
        plan == null) {
      return '请重新打开名单';
    }
    if (plan.availableExcellent != 0) return '请核对优秀人数';
    if (_selected.entries.any(
      (e) => (plan.scoreFor(e.key) != 89) != (e.value == '优秀'),
    )) {
      return '与平台已选等级不一致，请先在平台修改';
    }
    // 仅在暂停后核对为同一方案时沿用确认；手动修改、重试都需重新确认。
    if (!resume) {
      final excellent = [
        for (final row in plan.pending)
          if (plan.scoreFor(row.id) != 89)
            '${row.course} · ${row.teacher}  ${plan.scoreFor(row.id)} 分',
      ];
      final good = plan.pending.length - excellent.length;
      if (_screen == _Screen.connecting) {
        setState(() => _screen = _Screen.reviewing);
      }
      final action = await showDialog<String>(
        context: context,
        builder: (dialog) {
          _gradeDialog = ModalRoute.of<String>(dialog);
          return AlertDialog(
            scrollable: true,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 24,
            ),
            actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            title: Text(_gradeLocked ? '确认评分并提交' : '确认等级并提交'),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('优秀（${excellent.length} 门）'),
                if (excellent.isNotEmpty) Text(excellent.join('\n')),
                const SizedBox(height: 12),
                Text(
                  _gradeLocked
                      ? '等级已锁定。其余 $good 门良好 89 分，确认后自动填写并提交待评课程。'
                      : '其余 $good 门良好 89 分。确认后自动提交等级和各门课程的评分。',
                ),
                const SizedBox(height: 8),
                Text('通用评语：${plan.defaultComment}'),
                if (excellent.isNotEmpty)
                  Text('满分理由：${plan.defaultFullScoreReason}'),
                const Text('请按实际体验核对，可点「修改」调整。非满分若要求说明，将使用本门评语。'),
              ],
            ),
            actions: [
              Row(
                children: [
                  for (final option in const [
                    ('edit', '修改'),
                    ('cancel', '取消'),
                    ('confirm', '确认并提交'),
                  ])
                    Expanded(
                      flex: option.$1 == 'confirm' ? 5 : 3,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: option.$1 == 'confirm'
                            ? FilledButton(
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  minimumSize: const Size(0, 46),
                                ),
                                onPressed: () =>
                                    Navigator.pop(dialog, option.$1),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(option.$2),
                                ),
                              )
                            : TextButton(
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  minimumSize: const Size(0, 46),
                                ),
                                onPressed: () =>
                                    Navigator.pop(dialog, option.$1),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(option.$2),
                                ),
                              ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      );
      _gradeDialog = null;
      if (!mounted || rev != _rev || _stage != stage || plan != _plan) {
        return null;
      }
      if (!_foreground) {
        _notice('确认已中断，请重新核对等级');
        return null;
      }
      if (!_active(rev)) return null;
      if (action == 'edit') {
        setState(() {
          _hint = null;
          _screen = _Screen.selecting;
        });
        return null;
      }
      if (action != 'confirm') {
        _log.record('review_cancelled');
        _notice('已取消，未提交本次评价');
        return null;
      }
    }
    _log.record(
      'review_approved',
      count: plan.pending.length,
      quota: plan.excellentCount,
    );
    if (_gradeLocked) {
      _gradeUncertain = false;
      _pendingLockedPlan = null;
      await _rememberGrades(plan);
      if (_active(rev)) {
        if (onRubric) {
          _schedule();
        } else {
          _waitForCourses();
        }
      }
    } else {
      await _applyGrades(rev, plan);
    }
    return null;
  }

  Future<Map<String, dynamic>?> _confirmGrades() async {
    final channel = _channel;
    if (channel == null || _stage != 'grades') return null;
    try {
      return await channel
          .invokeMapMethod<String, dynamic>('confirmGrades')
          .timeout(const Duration(seconds: 24));
    } on TimeoutException {
      return {'status': 'blocked', 'detail': 'timeout'};
    } on Exception {
      return null;
    }
  }

  String? _safeDetail(Object? value) =>
      value is String && RegExp(r'^[a-z0-9_:-]{1,32}$').hasMatch(value)
      ? value
      : null;

  String _detailMessage(String fallback, String detail) {
    final reason = switch (detail) {
      'dialog' => '弹窗阻断',
      'challenge' => '验证阻断',
      'quota' => '名额不足',
      'disabled' => '操作暂不可用',
      'lock' => '已有填写操作正在进行',
      'timeout' => '等待平台响应超时',
      'obstructed' => '提交按钮被遮挡',
      'missing' => '未找到唯一的提交按钮',
      'incomplete' => '等级尚未选完',
      'page' => '请核对当前平台页面',
      'reason_pending' => '满分理由未能确认，请核对后重试',
      'stay' => '未切换到下一位教师',
      _ => fallback,
    };
    return teachingDiagnosticsEnabled ? '$reason ($detail)' : reason;
  }

  void _gradeFailure(
    String fallback,
    Map<String, dynamic>? response,
    int count,
  ) {
    final detail = _safeDetail(response?['detail']);
    if (detail == 'dialog' || detail == 'timeout' || detail == 'unconfirmed') {
      _handoff(_detailMessage(fallback, detail!));
      return;
    }
    if (detail == null) {
      _notice(fallback);
      return;
    }
    final step = switch (response?['reason']) {
      'precheck' => '检查名单',
      'open_picker' => '打开选级面板',
      'select_grade' => '选择等级',
      'readback' => '核对已填等级',
      'before_submit' => '提交前检查',
      'after_submit' => '等待平台确认',
      _ => null,
    };
    _notice(
      _detailMessage(fallback, detail),
      step: step == null ? null : '$step · 已核对 $count / $_total',
    );
  }

  Future<void> _applyGrades(int rev, TeachingEvaluationPlan plan) async {
    _begin(plan.pending.length, count: _selected.length);
    try {
      final store = await _store;
      if (!_active(rev)) return;
      await store?.save(plan, seed: _seed).timeout(const Duration(seconds: 5));
      if (!_active(rev)) return;
      _log.record(
        'grades_start',
        count: plan.pending.length,
        quota: plan.excellentCount,
      );
      final response = await _channel!
          .invokeMapMethod<String, dynamic>('applyGrades', {
            'excellent': plan.excellentCount,
            'rows': [
              for (final row in plan.pending)
                {
                  'course': row.course,
                  'teacher': row.teacher,
                  'grade': plan.scoreFor(row.id) == 89 ? '良好' : '优秀',
                },
            ],
          })
          .timeout(const Duration(seconds: 68));
      if (!_active(rev)) return;
      final result = _result(response, plan.pending.length, allowReason: false);
      _log.record('grades_${result.status}', count: result.count);
      if (result.status != 'done') {
        final message = _failure(result.status, result.count, false);
        if (result.status == 'interrupted' && response?['detail'] == null) {
          setState(() {
            _screen = _Screen.selecting;
            _writing = false;
            _hint = message;
          });
        } else {
          _gradeFailure(message, response, result.count);
        }
        return;
      }
      // 已填不等于锁定。先暂存在内存，取得明确回执或切到本问卷答卷页后才保存。
      if (response?['detail'] == 'locked') {
        await _rememberGrades(plan);
        if (!_active(rev)) return;
        _waitForCourses();
        return;
      }
      setState(() {
        _count = result.count;
        _hint = '正在提交等级';
      });
      _pendingGrades = plan;
      _submissionPending = true;
      final confirmation = await _confirmGrades();
      if (!_active(rev)) return;
      _submissionPending = false;
      _pendingGrades = null;
      final status = confirmation?['status'];
      final submitted = status == 'submitted' || status == 'left_grades';
      if (submitted) {
        await _rememberGrades(plan);
        if (!_active(rev)) return;
        _log.record('grades_confirmed', count: result.count);
        _waitForCourses();
      } else {
        _started = false;
        _gradeUncertain =
            confirmation == null ||
            status == 'page' ||
            confirmation['reason'] == 'after_submit' ||
            const {
              'unconfirmed',
              'already_sent',
              'timeout',
            }.contains(confirmation['detail']);
        if (_gradeUncertain) _log.record('grades_unknown');
        _gradeFailure(
          status == 'disabled' ? '等级已填好，请核对后点击确认并提交' : '提交结果未确认，请先核对平台状态',
          confirmation,
          result.count,
        );
      }
    } on TimeoutException {
      if (_active(rev)) _handoff('等级填写超时');
    } on Exception {
      if (_active(rev)) {
        _log.record('grades_interrupted');
        _notice('填写中断，请先核对平台上的等级');
      }
    }
  }

  Future<void> _rememberGrades(TeachingEvaluationPlan plan) async {
    _appliedAt = DateTime.now();
    _lastPlan = plan;
    _lastSeed = _seed;
    _started = true;
    try {
      final seed = _seed;
      await (await _store)
          ?.rememberApplied(plan, seed: seed)
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      _log.record('remember_failed');
    }
  }

  ({String status, int count}) _result(
    Map<String, dynamic>? value,
    int total, {
    required bool allowReason,
  }) {
    final status = value?['status'];
    final count = value?['count'];
    if (count is! int ||
        count < 0 ||
        count > total ||
        status is! String ||
        !{
          'done',
          'blocked',
          'changed',
          'unsupported',
          'interrupted',
          if (allowReason) 'reason_pending',
        }.contains(status) ||
        ((status == 'done' || status == 'reason_pending') && count != total)) {
      return (status: 'interrupted', count: 0);
    }
    return (status: status, count: count);
  }

  String _failure(String code, int count, bool rubric) {
    final prefix = count == 0 ? '' : '已核对 $count ${rubric ? '项，' : '门，'}';
    return prefix +
        switch (code) {
          'blocked' => rubric ? '请核对等级、页面提示和可填写项' : '操作受阻，请查看平台提示后重试',
          'changed' => rubric ? '已有内容或课程发生变化，请核对' : '名单或等级有变化，请重新选择',
          'unsupported' => rubric ? '未识别这份评分表，请手动核对' : '未识别等级表，请重新打开名单',
          _ => '填写中断，请核对网页已填内容',
        };
  }

  void _fillScore() {
    if (_writing || _stopping || !_foreground || _stage != 'rubric') return;
    _transitionAttempts = 0;
    setState(() => _screen = _Screen.connecting);
    unawaited(_score(++_rev, automatic: false));
  }

  Future<({String status, String? detail})> _rubricAction(String method) async {
    const unavailable = (status: 'page', detail: null);
    if (!_assisted || _stopping || !_active(_rev) || _stage != 'rubric') {
      return unavailable;
    }
    try {
      final response = await _channel!
          .invokeMapMethod<String, dynamic>(method)
          .timeout(Duration(seconds: method == 'submitRubric' ? 24 : 7));
      return (
        status: _safeDetail(response?['status']) ?? 'page',
        detail: _safeDetail(response?['detail']),
      );
    } on TimeoutException {
      return (status: 'blocked', detail: 'timeout');
    } on Exception {
      return unavailable;
    }
  }

  Future<({String status, String? detail})> _submitRubric() =>
      _rubricAction('submitRubric');

  void _completeRubric() {
    _next?.cancel();
    // 返回列表只证明发生了导航；直到平台明确显示全部完成才把这些课程计入完成数。
    _filled.addAll(_returned);
    _returned.clear();
    _log.record('list_done', count: _filled.length);
    setState(() {
      _rev++;
      _writing = _started = false;
      _hint = null;
      _screen = _Screen.completed;
    });
  }

  // 每次实际提交后才重置等待次数。SPA 重复通知、重绘或空白首帧都不能无限续期。
  Future<void> _advanceAfterSubmit(int rev) async {
    if (!_active(rev) || _stopping || _stage != 'rubric') return;
    void repeat() {
      if (_writing || !_foreground || _stage != 'rubric') return;
      _transitionAttempts = 0;
      unawaited(_advanceAfterSubmit(++_rev));
    }

    setState(() {
      _writing = true;
      _screen = _Screen.submitting;
      _hint = '正在查找待评课程';
    });
    while (_active(rev) && _stage == 'rubric' && !_stopping) {
      if (++_transitionAttempts > 36) {
        _log.record('list_timeout');
        _handoff('课程列表加载超时');
        return;
      }
      final result = await _rubricAction('advanceRubric');
      if (!_active(rev)) return;
      if (_stage != 'rubric') {
        _notice('课程页面已切换，请核对平台状态', retry: false);
        return;
      }
      switch (result.status) {
        case 'all_done':
          _completeRubric();
          return;
        case 'stay':
        case 'advanced':
          _log.record('list_open');
          _schedule(nextCourse: true);
          return;
        case 'course_done':
        case 'wait':
          // 课程内标签全部完成并不等于问卷清零。等待返回链接挂载或平台自动回列表。
          if (_transitionAttempts == 1) {
            _log.record(
              result.status == 'course_done' ? 'course_done' : 'list_wait',
            );
          }
          await _delay(const Duration(milliseconds: 450));
          continue;
        default:
          if (result.detail == 'dialog' || result.detail == 'timeout') {
            _handoff(_detailMessage('未能切换教师', result.detail!));
            return;
          }
          _notice(
            _detailMessage('未能切换教师', result.detail ?? result.status),
            onRetry: repeat,
          );
          return;
      }
    }
  }

  void _offerCurrentBatch({required bool fallback}) {
    _notice(
      fallback ? '按平台已锁定的等级评分' : '继续上次的评分方案',
      step: fallback
          ? '仅在每门课程的分数区间明确时，填写优秀 100 分、良好 89 分并提交。'
          : '核对课程与已保存方案后，自动填写并提交待评课程。',
      actionLabel: '自动填写并提交',
      onRetry: () {
        if (_screen != _Screen.notice || _stage != 'rubric' || !_foreground) {
          return;
        }
        _started = true;
        _allowLearnedGrade = fallback;
        if (fallback) _seed = Random.secure().nextInt(1 << 31);
        _log.record('review_approved');
        _fillScore();
      },
    );
  }

  Future<void> _score(
    int rev, {
    required bool automatic,
    String? resumeCourse,
  }) async {
    if (!_assisted ||
        _stopping ||
        !_active(rev) ||
        _writing ||
        _stage != 'rubric') {
      return;
    }
    _currentCourse = null;
    _courseLabel = null;
    try {
      const attempts = 51;
      var dialogReads = 0;
      final deadline = DateTime.now().add(const Duration(seconds: 16));
      for (var i = 0; i < attempts; i++) {
        if (!_active(rev)) return;
        final raw = await _channel!
            .invokeMethod<String>('rubric')
            .timeout(const Duration(seconds: 5));
        if (!_active(rev)) return;
        final data = _readMap(raw, limit: 16384);
        if (data?['error'] == 'dialog') {
          // antd 先挂载空遮罩再显示标题和按钮。遮罩入场/退场时尚不能判为陌生弹窗。
          if (++dialogReads <= 4 &&
              i + 1 < attempts &&
              DateTime.now().isBefore(deadline)) {
            await _delay(const Duration(milliseconds: 320));
            continue;
          }
          _handoff('答卷有未识别的弹窗');
          return;
        }
        dialogReads = 0;
        if (data?['error'] == 'challenge') {
          _notice('请先在平台完成验证');
          return;
        }
        if (((automatic && raw == null) || data?['waiting'] != null) &&
            i + 1 < attempts &&
            DateTime.now().isBefore(deadline)) {
          await _delay(const Duration(milliseconds: 320));
          continue;
        }
        if (data
            case {
              'course': String course,
              'teacher': String teacher,
              'maxima': List<Object?> list,
            }
            when course.trim().isNotEmpty &&
                teacher.trim().isNotEmpty &&
                list.length >= 7 &&
                list.length <= 20 &&
                list.every((n) => n is int && (n == 5 || n == 10 || n == 15))) {
          final maxima = list.cast<int>();
          if (maxima.reduce((a, b) => a + b) != 100) {
            _log.record('rubric_unsupported');
            _notice('细则满分不是 100，请核对问卷');
            return;
          }
          if (course.length > 240 || teacher.length > 100) {
            _notice('未能识别当前课程', retry: false);
            return;
          }
          final previous = _pendingLockedPlan ?? _lastPlan;
          final matches = previous?.entries
              .where(
                (e) => e.survey.course == course && e.survey.teacher == teacher,
              )
              .toList();
          var saved = previous != null
              ? (matches!.length == 1
                    ? (
                        entry: matches.single,
                        seed: _pendingLockedPlan != null ? _seed : _lastSeed!,
                      )
                    : null)
              : await (await _store)
                    ?.appliedEntry(course, teacher)
                    .timeout(const Duration(seconds: 5));
          if (!_active(rev)) return;
          final excellent = data['excellent'];
          if (saved == null) {
            if (previous != null ||
                excellent is! bool ||
                (_started && !_allowLearnedGrade)) {
              _log.record('rubric_unmatched');
              _notice('当前课程没有匹配的等级方案', retry: false);
              return;
            }
            if (!_started) {
              _offerCurrentBatch(fallback: true);
              return;
            }
            // 仅在平台明确给出分数区间、且本人选择按平台等级继续时使用。
            final id = jsonEncode([
              for (final field in [course, teacher])
                field.replaceAll(RegExp(r'[\s\u200b]+'), ''),
            ]);
            final draft = TeachingEvaluationPlan([
              TeachingSurvey(id: id, course: course, teacher: teacher),
            ], remainingExcellent: excellent ? 1 : 0);
            if (excellent) draft.setExcellent(id, true);
            _prepareFeedback(draft);
            saved = (entry: draft.entryFor(id), seed: _seed);
          }
          final entry = saved.entry;
          if ((excellent != null && excellent != (entry.score >= 90)) ||
              _uncertainCourses.contains(entry.id)) {
            _log.record('course_mismatch');
            _notice(
              _uncertainCourses.contains(entry.id)
                  ? '本门提交结果待核对，未重复提交'
                  : '平台等级与已存方案不一致，请核对当前课程',
              retry: false,
            );
            return;
          }
          if (resumeCourse != null && entry.id != resumeCourse) {
            _started = false;
            _notice('课程已切换，请核对后再填写', retry: false);
            return;
          }
          // 切换标签后 React 可能暂时仍返回上一位。只重读，绝不再次提交。
          if (_filled.contains(entry.id) || _returned.contains(entry.id)) {
            if (automatic &&
                i + 1 < attempts &&
                DateTime.now().isBefore(deadline)) {
              await _delay(const Duration(milliseconds: 320));
              continue;
            }
            _handoff('平台仍显示上一门课程，请核对提交结果');
            return;
          }
          _currentCourse = entry.id;
          _courseLabel = '$course · $teacher · ${entry.score} 分';
          if (!_started) {
            if (_pendingLockedPlan != null) {
              final error = await _reviewGrades();
              if (error != null && _active(rev)) _notice(error);
            } else {
              _offerCurrentBatch(fallback: false);
            }
            return;
          }
          final minComment = data['minComment'];
          if (minComment is int && entry.comment.trim().length < minComment) {
            _handoff('本门评语不足 $minComment 字，请按实际体验补充');
            return;
          }
          _started = true;
          await _applyAndSubmitRubric(rev, entry, maxima, saved.seed);
        } else {
          if (resumeCourse != null) {
            _started = false;
            _notice('课程已切换，请核对后再填写', retry: false);
          } else if (data?['listing'] == true) {
            await _advanceAfterSubmit(rev);
          } else if (data?['waiting'] != null || (raw == null && automatic)) {
            _handoff('答卷加载超时');
          } else {
            _log.record('rubric_unsupported');
            _notice('请打开对应课程，查看平台提示');
          }
        }
        return;
      }
    } on TimeoutException {
      if (_active(rev)) _handoff('评分操作超时');
    } on Exception {
      _log.record('rubric_interrupted');
      if (_active(rev)) {
        if (_submissionPending && _currentCourse != null) {
          _uncertainCourses.add(_currentCourse!);
        }
        _submissionPending = false;
        _notice(
          '评分中断，请先核对已填内容',
          retry: !_uncertainCourses.contains(_currentCourse),
        );
      }
    }
  }

  Future<void> _applyAndSubmitRubric(
    int rev,
    TeachingEvaluationEntry entry,
    List<int> maxima,
    int seed,
  ) async {
    final plan = {
      'course': entry.survey.course,
      'teacher': entry.survey.teacher,
      'maxima': maxima.toList(),
      'scores': distributeTeachingScoreForEntry(entry, maxima, seed: seed),
      'score': entry.score,
      'fullScoreReason': entry.fullScoreReason,
      'comment': entry.comment,
    };
    _begin(maxima.length);
    // 理由阈值由平台配置，并非只有满分。仅在平台明确要求时补填一次。
    for (var attempt = 0; attempt < 2; attempt++) {
      final response = await _channel!
          .invokeMapMethod<String, dynamic>('applyRubric', plan)
          .timeout(const Duration(seconds: 23));
      if (!_active(rev) || _stopping) return;
      final result = _result(response, maxima.length, allowReason: true);
      _log.record('rubric_${result.status}', count: result.count);
      if (result.status != 'done' && result.status != 'reason_pending') {
        final message = _failure(result.status, result.count, true);
        final detail = _safeDetail(response?['detail']);
        if (detail == 'dialog' || detail == 'timeout') {
          _handoff(_detailMessage(message, detail!));
          return;
        }
        _notice(detail == null ? message : _detailMessage(message, detail));
        return;
      }
      setState(() {
        _count = result.count;
        _screen = _Screen.submitting;
      });
      _submissionPending = true;
      final submitted = await _submitRubric();
      if (!_active(rev) || _stopping) return;
      _submissionPending = false;
      if (_stage != 'rubric') {
        _uncertainCourses.add(entry.id);
        _started = false;
        _notice(_detailMessage('评分页面已切换', 'page'), retry: false);
        return;
      }
      if (submitted.status == 'reason_pending' && attempt == 0) {
        setState(() => _screen = _Screen.running);
        continue;
      }
      if (submitted.status == 'returned') {
        _returned.add(entry.id);
        _log.record('course_returned');
        _transitionAttempts = 0;
        _schedule(nextCourse: true);
        return;
      }
      if (submitted.status == 'next' ||
          submitted.status == 'submitted_current') {
        _filled.add(entry.id);
        _log.record('course_submitted', count: _filled.length);
        _transitionAttempts = 0;
        if (submitted.status == 'next') {
          _schedule(nextCourse: true);
        } else {
          await _advanceAfterSubmit(rev);
        }
        return;
      }
      final uncertain =
          submitted.status == 'page' ||
          submitted.status == 'done' ||
          (submitted.status == 'blocked' &&
              !const {
                'missing',
                'disabled',
                'lock',
              }.contains(submitted.detail)) ||
          const {
            'timeout',
            'interrupted',
            'already_sent',
            'unconfirmed',
          }.contains(submitted.detail);
      if (uncertain) {
        _uncertainCourses.add(entry.id);
        _log.record('course_unknown');
      }
      if (submitted.detail == 'dialog' ||
          submitted.detail == 'timeout' ||
          submitted.detail == 'unconfirmed') {
        _handoff(_detailMessage('评分提交结果待核对', submitted.detail!));
        return;
      }
      _notice(
        _detailMessage('评分提交未完成', submitted.detail ?? submitted.status),
        retry: !uncertain,
      );
      return;
    }
  }

  Future<void> _create(AndroidViewController view, int generation) async {
    try {
      await view.create();
    } catch (_) {
      if (mounted && generation == _generation) _fail('请检查 Android 系统 WebView');
    }
  }

  Widget _portal() {
    final generation = _generation;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      return TeachingWindowsPortal(
        key: ValueKey(generation),
        viewType: _type,
        studentId: widget.studentId,
        assisted: _assisted,
        visible: _platform && !_loading,
        onCreated: (id) => unawaited(_attach(id, generation)),
        onFailure: () {
          if (mounted && generation == _generation) {
            _fail('无法创建 Windows 内嵌页面', 'web_unsupported');
          }
        },
      );
    }
    return PlatformViewLink(
      key: ValueKey(generation),
      viewType: _type,
      surfaceFactory: (_, controller) => AndroidViewSurface(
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
          creationParams: {
            'studentId': widget.studentId.trim(),
            'assisted': _assisted,
          },
          creationParamsCodec: const StandardMessageCodec(),
          layoutDirection: TextDirection.ltr,
          onFocus: () => params.onFocusChanged(true),
        );
        view.addOnPlatformViewCreatedListener(params.onPlatformViewCreated);
        view.addOnPlatformViewCreatedListener(
          (id) => unawaited(_attach(id, generation)),
        );
        unawaited(_create(view, generation));
        return view;
      },
    );
  }

  Widget _portalBody() {
    if (_error case final message?) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                setState(() {
                  _webReleased = false;
                  _loading = true;
                  _error = null;
                  _watchLoading();
                });
              },
              child: const Text('重新打开'),
            ),
            TextButton(
              onPressed: () => _openInBrowser(context),
              child: const Text('用浏览器打开'),
            ),
          ],
        ),
      );
    }
    return Stack(
      children: [
        Positioned.fill(child: _portal()),
        if (_loading) const LinearProgressIndicator(),
      ],
    );
  }

  Widget _status(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final progress =
        _screen == _Screen.running ||
        _screen == _Screen.submitting ||
        _screen == _Screen.paused;
    final paused = _screen == _Screen.paused;
    final notice = _screen == _Screen.notice;
    final completed = _screen == _Screen.completed;
    final title = switch (_screen) {
      _Screen.notice => _hint!,
      _Screen.completed => '全部课程评价已完成',
      _Screen.submitting => _hint ?? '正在提交评分',
      _Screen.reviewing => '等待确认等级',
      _Screen.paused => '已暂停',
      _Screen.running =>
        _hint ?? (_stage == 'grades' ? '正在自动填写等级' : '正在自动填写评分'),
      _ when _loading => '正在连接教学评价平台',
      _ when _waitingRubric => '正在等待课程评分',
      _ => switch (_stage) {
        'login' => _hint ?? '正在准备登录',
        'grades' => '正在读取教师名单',
        'rubric' => '正在匹配课程',
        _ => '正在查找期末评价',
      },
    };
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 34,
                backgroundColor: colors.primaryContainer,
                foregroundColor: colors.onPrimaryContainer,
                child: Icon(
                  paused
                      ? Icons.pause_rounded
                      : completed
                      ? Icons.check_rounded
                      : notice
                      ? Icons.info_outline_rounded
                      : progress
                      ? Icons.edit_note_rounded
                      : Icons.school_outlined,
                  size: 36,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (_stage == 'rubric' &&
                  progress &&
                  _hint == null &&
                  _courseLabel != null) ...[
                const SizedBox(height: 10),
                Text(
                  _courseLabel!,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              if (_filled.isNotEmpty && (completed || _stage == 'rubric')) ...[
                const SizedBox(height: 12),
                Text('已完成 ${_filled.length} 门课程'),
              ],
              if (notice || completed) ...[
                if (_noticeStep case final step? when notice) ...[
                  const SizedBox(height: 12),
                  Text(step, textAlign: TextAlign.center),
                ],
                const SizedBox(height: 24),
                if (notice && _retry != null) ...[
                  FilledButton(
                    onPressed: _retry,
                    child: Text(
                      _actionLabel ??
                          (_stage == 'rubric' &&
                                  !_started &&
                                  _currentCourse != null
                              ? '自动填写并提交'
                              : '重试'),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                TextButton(onPressed: _reveal, child: const Text('查看平台页面')),
              ] else if (_screen == _Screen.submitting && _hint != null) ...[
                const SizedBox(height: 18),
                const LinearProgressIndicator(),
                TextButton(onPressed: _pause, child: const Text('暂停填写')),
              ] else if (progress) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    '$_count / $_total',
                    style: theme.textTheme.headlineMedium,
                  ),
                ),
                const SizedBox(height: 16),
                LinearProgressIndicator(
                  value: _total == 0 ? 0 : _count / _total,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(8),
                ),
                const SizedBox(height: 14),
                if (_stage == 'grades' && _plan != null)
                  Text(
                    '优秀 ${_plan!.excellentCount} 人 · 良好 ${_total - _plan!.excellentCount} 人',
                    style: theme.textTheme.bodyMedium,
                  ),
                const SizedBox(height: 28),
                if (paused) ...[
                  FilledButton.icon(
                    onPressed: _stopping ? null : _resume,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(_stopping ? '暂停中' : '继续填写'),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _stopping ? null : _reveal,
                    child: const Text('查看平台页面'),
                  ),
                ] else
                  OutlinedButton.icon(
                    onPressed: _pause,
                    icon: const Icon(Icons.pause_rounded),
                    label: const Text('暂停填写'),
                  ),
              ] else if (_screen == _Screen.connecting) ...[
                const SizedBox(height: 18),
                const SizedBox(width: 154, child: LinearProgressIndicator()),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _nativeBody(BuildContext context) => switch (_screen) {
    _Screen.login => TeachingLoginPanel(
      studentId: widget.studentId,
      fill: _fillLogin,
    ),
    _Screen.selecting => TeachingSelectionPanel(
      key: ObjectKey(_plan),
      plan: _plan!,
      fixedGrades: _selected.keys.toSet(),
      apply: _reviewGrades,
    ),
    _ => _status(context),
  };

  @override
  Widget build(BuildContext context) {
    if (!_supportsEmbeddedEvaluation) {
      return Scaffold(
        appBar: AppBar(title: const Text('教学评价')),
        body: const Center(child: TeachingEvaluationTile()),
      );
    }
    final theme = Theme.of(context);
    final showWeb = _platform || _error != null;
    final practical =
        _assisted && _error == null && !_loading && _screen == _Screen.platform;
    final title = !_assisted
        ? '教学评价'
        : _screen == _Screen.selecting
        ? '选择优秀'
        : practical && _stage == 'login'
        ? '登录验证'
        : '我帮你填';
    return PopScope<void>(
      canPop: _channel == null && !_writing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        appBar: AppBar(
          title: FittedBox(fit: BoxFit.scaleDown, child: Text(title)),
          leading: BackButton(onPressed: _back),
          actions: [
            if (practical && _stage == 'grades')
              TextButton(onPressed: _schedule, child: const Text('读取名单')),
            if (practical && _stage == 'login')
              TextButton(onPressed: _schedule, child: const Text('返回助手')),
            if (practical && _stage == 'rubric')
              TextButton(onPressed: _fillScore, child: const Text('填写评分')),
            if (_assisted && !_writing && !_stopping)
              PopupMenuButton<String>(
                tooltip: '更多操作',
                onSelected: (key) {
                  if (key == 'log') unawaited(_log.show(context));
                  if (key == 'web') _reveal();
                  if (key == 'return') _schedule();
                  if (key == 'exit') {
                    if (_screen == _Screen.selecting) {
                      unawaited(_back());
                    } else {
                      Navigator.pop(context);
                    }
                  }
                },
                itemBuilder: (_) => [
                  if (!showWeb &&
                      _screen != _Screen.notice &&
                      _screen != _Screen.completed &&
                      _screen != _Screen.paused)
                    const PopupMenuItem(value: 'web', child: Text('查看平台页面')),
                  if (practical && _stage != 'rubric')
                    const PopupMenuItem(value: 'return', child: Text('返回助手')),
                  if (teachingDiagnosticsEnabled)
                    const PopupMenuItem(value: 'log', child: Text('诊断日志')),
                  const PopupMenuItem(value: 'exit', child: Text('退出教评')),
                ],
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              if ((practical || _screen == _Screen.selecting) && _hint != null)
                Material(
                  color: theme.colorScheme.surfaceContainerHigh,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
                    child: _screen == _Screen.selecting
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(_hint!, style: theme.textTheme.bodyMedium),
                              Wrap(
                                alignment: WrapAlignment.end,
                                spacing: 8,
                                children: [
                                  TextButton(
                                    onPressed: _reveal,
                                    child: const Text('查看平台页面'),
                                  ),
                                  FilledButton(
                                    onPressed: _schedule,
                                    child: const Text('重试'),
                                  ),
                                ],
                              ),
                            ],
                          )
                        : Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _hint!,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                              IconButton(
                                tooltip: '收起提示',
                                onPressed: () => setState(() => _hint = null),
                                icon: const Icon(Icons.close, size: 18),
                              ),
                            ],
                          ),
                  ),
                ),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // 必须保持同一 WebView 及其尺寸，避免重载会话。原生面板遮盖时禁止网页收触控、焦点与读屏。
                    ExcludeFocus(
                      excluding: !showWeb,
                      child: ExcludeSemantics(
                        excluding: !showWeb,
                        child: IgnorePointer(
                          ignoring: !showWeb,
                          child: _portalBody(),
                        ),
                      ),
                    ),
                    if (!showWeb)
                      Material(
                        color: theme.scaffoldBackgroundColor,
                        child: _nativeBody(context),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
