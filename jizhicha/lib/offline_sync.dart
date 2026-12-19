import 'academic_calendar.dart';
import 'jwxt_client.dart';
import 'schedule_cache_store.dart';
import 'sync_cooldown.dart';
import 'widget_schedule_store.dart';

class OfflineSyncResult {
  final int savedTermCount;
  final int gradeCount;
  final List<String> failedTerms;
  final List<String> failedGradeTerms;
  final bool gradesUpdated;
  final bool schedulesUpdated;
  final bool schedulesSkipped;
  final bool schedulesFetchedAll;
  final bool gradesFetchedAll;
  final String? savedScheduleTerm;
  final String? savedGradeTerm;
  final int emptyScheduleCount;

  const OfflineSyncResult({
    required this.savedTermCount,
    required this.gradeCount,
    required this.failedTerms,
    required this.failedGradeTerms,
    required this.gradesUpdated,
    required this.schedulesUpdated,
    required this.schedulesSkipped,
    this.schedulesFetchedAll = false,
    this.gradesFetchedAll = false,
    this.savedScheduleTerm,
    this.savedGradeTerm,
    this.emptyScheduleCount = 0,
  });

  String get scheduleMessage {
    if (schedulesSkipped) return '使用已保存的课表';
    if (!schedulesUpdated) {
      return failedTerms.isEmpty ? '暂无已发布课表' : '课表更新失败，请稍后重试';
    }
    final result = schedulesFetchedAll
        ? '已更新 $savedTermCount 个学期课表'
        : '已更新 ${savedScheduleTerm ?? '最新一期'} 课表';
    return [
      result,
      if (failedTerms.isNotEmpty) '${failedTerms.length} 个学期失败',
      if (schedulesFetchedAll && emptyScheduleCount > 0)
        '$emptyScheduleCount 个学期暂无课表',
    ].join('，');
  }

  String get gradeMessage {
    if (!gradesUpdated) {
      return failedGradeTerms.isEmpty ? '本次未更新成绩' : '成绩更新失败，请稍后重试';
    }
    final scope = gradesFetchedAll
        ? (failedGradeTerms.isEmpty ? '全部学期' : '部分学期')
        : savedGradeTerm ?? '最新学期';
    final result = gradeCount == 0
        ? '$scope暂无成绩'
        : '已更新$scope成绩（$gradeCount 条）';
    return failedGradeTerms.isEmpty
        ? result
        : '$result，${failedGradeTerms.length} 个学期失败';
  }

  String message({required bool schedules, required bool grades}) => [
    if (schedules && !schedulesSkipped) scheduleMessage,
    if (grades) gradeMessage,
    if (schedulesSkipped && !grades) scheduleMessage,
  ].join('；');
}

/// 教务认证成功后同步离线数据。
///
/// 首次认证会把所有配置学期中能成功返回的课表和成绩都写入本地；
/// 已有本地快照后，普通登录只更新最新成绩，手动更新则可指定一个学期，
/// 或通过 [GradeSyncScope.all] 查询全部成绩。课表首次全量抓取后不再删除
/// 其它学期文件，指定学期更新也只替换对应缓存。
/// 主页只读取这里写下来的本地静态文件，不会因为切换课表或成绩页面再次
/// 访问校园网。
Future<OfflineSyncResult> syncOfflineUserData({
  required String studentId,
  void Function(String message)? onProgress,
  GradeSyncScope gradeSyncScope = GradeSyncScope.latest,
  bool syncSchedules = true,
  bool forceScheduleSync = false,
  bool fetchAllSchedules = false,
  String? scheduleTerm,
  String? gradeTerm,
  bool syncGrades = true,
  JwxtClient? client,
  DataSyncCooldownController? cooldown,
}) async {
  client ??= JwxtClient();
  cooldown ??= dataSyncCooldown;
  final htmlByTerm = <String, String>{};
  final failedTerms = <String>[];
  var emptyScheduleCount = 0;
  final terms = AcademicCalendar.terms;
  final hadScheduleBefore = await _hasLocalSchedule(studentId);
  final hadGradesBefore = await _hasLocalGrades(studentId);
  final normalizedScheduleTerm = scheduleTerm?.trim();
  final normalizedGradeTerm = gradeTerm?.trim();
  final shouldSyncSchedules =
      syncSchedules &&
      (forceScheduleSync ||
          fetchAllSchedules ||
          normalizedScheduleTerm?.isNotEmpty == true ||
          !hadScheduleBefore);
  final schedulesFetchedAll =
      shouldSyncSchedules &&
      (fetchAllSchedules ||
          (!hadScheduleBefore && normalizedScheduleTerm?.isNotEmpty != true));
  final scheduleQueryTerms = normalizedScheduleTerm?.isNotEmpty == true
      ? <String>[normalizedScheduleTerm!]
      : terms;
  final gradeQueryTerms = normalizedGradeTerm?.isNotEmpty == true
      ? <String>[normalizedGradeTerm!]
      : (gradeSyncScope == GradeSyncScope.all || !hadGradesBefore)
      ? terms
      : <String>[AcademicCalendar.latestAvailableTerm];
  final gradesFetchedAll =
      syncGrades &&
      normalizedGradeTerm?.isNotEmpty != true &&
      (gradeSyncScope == GradeSyncScope.all || !hadGradesBefore);

  final resourcesToSync = <SyncResource>[
    if (shouldSyncSchedules) SyncResource.schedule,
    if (syncGrades) SyncResource.grade,
  ];
  if (!cooldown.tryStartAll(resourcesToSync)) {
    final blocked = resourcesToSync.firstWhere(
      cooldown.isCooling,
      orElse: () => SyncResource.schedule,
    );
    final label = blocked == SyncResource.schedule ? '课表' : '成绩';
    throw '$label更新冷却中，还需 ${cooldown.remainingText(blocked)} 后重试';
  }

  if (shouldSyncSchedules) {
    // 首次认证查询所有配置学期；普通/手动“最新”更新按新旧顺序回退，
    // 新学期未发布时继续尝试第二新的已发布课表；指定学期只查那一学期。
    for (var index = 0; index < scheduleQueryTerms.length; index++) {
      final term = scheduleQueryTerms[index];
      onProgress?.call(
        schedulesFetchedAll
            ? '正在获取课表 ${index + 1}/${scheduleQueryTerms.length}：$term'
            : '正在查找最新课表：$term',
      );
      try {
        final html = await client
            .fetchScheduleHtml(term)
            .timeout(const Duration(seconds: 30));
        if (html.trim().isEmpty) throw '课表响应为空';
        if (parseScheduleHtml(html).isEmpty) {
          // 空表通常表示该学期尚未发布；继续尝试第二新学期。
          emptyScheduleCount++;
          continue;
        }
        htmlByTerm[term] = html;
        if (!schedulesFetchedAll) break;
      } catch (_) {
        failedTerms.add(term);
      }
    }
  }

  GradeFetchResult gradeResult;
  if (syncGrades) {
    final gradeTerms = gradeQueryTerms;
    onProgress?.call(
      gradesFetchedAll
          ? '正在更新全部学期成绩…'
          : normalizedGradeTerm?.isNotEmpty == true
          ? '正在更新成绩：$normalizedGradeTerm…'
          : '正在更新最新学期成绩…',
    );
    try {
      gradeResult = await client
          .getAllGrades(terms: gradeTerms)
          .timeout(const Duration(minutes: 2));
    } catch (_) {
      gradeResult = GradeFetchResult(
        grades: const [],
        failedTerms: List<String>.from(gradeTerms),
      );
    }
  } else {
    gradeResult = const GradeFetchResult(
      grades: [],
      failedTerms: [],
      successfulTerms: [],
    );
  }
  final savedGrades = gradeResult.successfulTerms.toSet()
    ..removeAll(gradeResult.failedTerms);
  if (htmlByTerm.isNotEmpty || savedGrades.isNotEmpty) {
    onProgress?.call('正在写入本地离线主页…');
    await UserDataCacheStore.saveSnapshot(
      studentId: studentId,
      scheduleHtmlByTerm: htmlByTerm,
      grades: gradeResult.grades,
      // “全部学期”仅指校历中仍可查询的学期，不能覆盖更早的本地归档。
      replaceGrades: false,
      replaceGradeTerms: savedGrades,
    );
    if (htmlByTerm.isNotEmpty) {
      await WidgetScheduleStore.writeCurrentSchedule(studentId);
    }
  }
  return OfflineSyncResult(
    savedTermCount: htmlByTerm.length,
    gradeCount: gradeResult.grades.length,
    failedTerms: failedTerms,
    failedGradeTerms: gradeResult.failedTerms,
    gradesUpdated: savedGrades.isNotEmpty,
    schedulesUpdated: htmlByTerm.isNotEmpty,
    schedulesSkipped: syncSchedules && !shouldSyncSchedules,
    schedulesFetchedAll: schedulesFetchedAll,
    gradesFetchedAll: gradesFetchedAll,
    savedScheduleTerm: htmlByTerm.keys.firstOrNull,
    savedGradeTerm: savedGrades.firstOrNull,
    emptyScheduleCount: emptyScheduleCount,
  );
}

/// 判断当前账号是否已经有可展示的课表。兼容早期版本的单学期缓存，
/// 这样普通登录不会因为升级后找不到 profile 而重复抓取全部课表。
Future<bool> _hasLocalSchedule(String studentId) async {
  final profile = await UserDataCacheStore.loadProfile(studentId);
  if (profile != null && profile.scheduleTerms.isNotEmpty) return true;
  return await ScheduleCacheStore.loadLatest(studentId) != null;
}

Future<bool> _hasLocalGrades(String studentId) async {
  final profile = await UserDataCacheStore.loadProfile(studentId);
  if (profile?.hasGrades == true) return true;
  return (await UserDataCacheStore.loadGrades(studentId)).isNotEmpty;
}
