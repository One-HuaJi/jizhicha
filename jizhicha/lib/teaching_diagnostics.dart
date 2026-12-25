import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'teaching_plan_store.dart';

const teachingDiagnosticsEnabled = bool.fromEnvironment(
  'JIZHICHA_EVALUATION_LOG',
);

class TeachingDiagnostics {
  TeachingDiagnostics({
    required String studentId,
    this.enabled = teachingDiagnosticsEnabled,
    FlutterSecureStorage? storage,
  }) : _storage = storage ?? const FlutterSecureStorage(),
       _key = studentId.trim().isEmpty
           ? null
           : 'jizhicha.teaching.log.v1.${sha256.convert(utf8.encode(studentId.trim()))}';

  final bool enabled;
  final FlutterSecureStorage _storage;
  final String? _key;
  static const _events = {
    'opened': '打开教学评价',
    'web_ready': '页面已加载',
    'web_failed': '页面加载失败',
    'web_blocked': '已拦截外部页面',
    'web_timeout': '页面加载超时',
    'web_unsupported': '系统网页组件不可用',
    'login_filled': '登录信息已填入',
    'login_school': '请先选择湖南科技学院',
    'login_page': '未识别到登录页',
    'login_fields': '登录栏位不明确',
    'login_failed': '未能填入登录信息',
    'school_ready': '学校及登录栏已就绪',
    'session_reused': '已进入平台首页',
    'grades_confirmed': '平台已确认等级',
    'grades_completed': '平台显示等级已完成',
    'grades_opening': '正在进入课程列表',
    'grades_unknown': '等级提交结果待核对',
    'dialog_grades': '等级页弹窗区域（九宫格）',
    'dialog_rubric': '评分页弹窗区域（九宫格）',
    'list_wait': '等待课程列表加载',
    'list_open': '已打开待评课程',
    'list_timeout': '等待课程切换超时',
    'list_done': '平台显示无待评课程',
    'course_done': '当前课程已完成',
    'course_submitted': '已确认本轮评分',
    'course_returned': '已从答卷返回，等待列表核对',
    'course_unknown': '评分提交结果待核对',
    'course_mismatch': '已锁等级与方案不符',
    'review_cancelled': '用户已取消',
    'review_approved': '用户已确认方案',
    'survey_opened': '已进入期末评价',
    'work_paused': '已暂停填写',
    'work_resumed': '正在继续填写',
    'school_manual': '需要手动选校',
    'grades_done': '平台等级已填',
    'grades_start': '开始填写等级',
    'grades_changed': '名单、名额或选项已改变',
    'grades_blocked': '等级页有弹窗或不可编辑',
    'grades_unsupported': '未识别等级页',
    'grades_interrupted': '等级填写中断',
    'rubric_done': '当前课程已填',
    'rubric_changed': '课程或已有评分冲突',
    'rubric_blocked': '评分表单不可编辑',
    'rubric_unsupported': '未识别当前细则',
    'rubric_interrupted': '评分填写中断',
    'rubric_reason_pending': '等待满分理由栏',
    'rubric_unmatched': '未找到对应课程的评分方案',
    'remember_failed': '未能保存跨页面评分记录',
    'read_start': '开始读取名单',
    'read_ok': '名单读取成功',
    'read_failed': '名单读取失败',
    'read_timeout': '名单读取超时',
    'read_origin': '页面来源不匹配',
    'read_page': '未到等级选择页',
    'read_header': '未识别名额',
    'read_bands': '分数区间不匹配',
    'read_counts': '名单数量不匹配',
    'read_row': '课程行不完整',
    'read_duplicate': '教师课程重复',
    'read_limit': '页面超过读取上限',
    'read_unsupported': '页面结构不匹配',
    'read_invalid': '名单校验失败',
    'roster_total': '页面声明课程数',
    'roster_row': '未识别的行号',
    'roster_fields': '该行字段数',
    'roster_depth': '该行嵌套层数',
    'plan_restored': '方案已恢复',
    'restore_failed': '方案恢复失败',
    'plan_saved': '方案已保存',
    'save_failed': '方案保存失败',
    'verify_ok': '名单核对通过',
    'verify_changed': '名单已变化',
    'verify_incomplete': '等级选择未完成',
    'run_start': '开始本地运行',
    'run_restore_failed': '保存后回读不一致',
    'run_full': '满分课程',
    'run_99': '99 分课程',
    'run_good': '89 分课程',
    'run_items': '每门模拟细则',
    'run_ok': '本地运行完成',
    'run_failed': '本地配分未通过',
    'plan_edit': '编辑方案',
    'show_portal': '返回问卷',
    'show_plan': '查看方案',
    'closed': '退出教学评价',
  };

  List<List<Object?>> _memory = [];
  bool _memoryOnly = false;

  static bool _validNumber(int? n) => n == null || n >= 0 && n <= 999;

  // 只接受白名单阶段和计数；不记录网页原文、表单、教师或账号。
  void rosterFailure(Map<Object?, Object?> data) {
    int? number(String key) {
      final n = data[key];
      return n is int && _validNumber(n) ? n : null;
    }

    final stage = data['error'];
    final event =
        stage is String &&
            stage.length <= 16 &&
            const {
              'origin',
              'page',
              'header',
              'bands',
              'counts',
              'row',
              'duplicate',
              'limit',
              'unsupported',
            }.contains(stage)
        ? 'read_$stage'
        : 'read_invalid';
    record(event, count: number('choices'));
    if (number('total') case final total?) {
      record('roster_total', count: total, quota: number('excellent'));
    }
    for (final key in ['row', 'fields', 'depth']) {
      if (number(key) case final n?) record('roster_$key', count: n);
    }
  }

  Future<List<List<Object?>>> _read() async {
    final key = _key;
    if (key == null || _memoryOnly) return _memory;
    try {
      final raw = await _storage.read(key: key);
      if (raw == null || raw.length > 16000) return [];
      final rows = jsonDecode(raw);
      if (rows is! List || rows.length > 80) return [];
      final valid = <List<Object?>>[];
      for (final row in rows) {
        if (row case [int ms, String event, int? count, int? quota]) {
          if (ms >= 0 &&
              ms <= 253402300799999 &&
              _events.containsKey(event) &&
              _validNumber(count) &&
              _validNumber(quota)) {
            valid.add([ms, event, count, quota]);
          }
        }
      }
      return valid;
    } on FormatException {
      return [];
    } catch (_) {
      _memoryOnly = true;
      return _memory;
    }
  }

  void record(String event, {int? count, int? quota}) {
    if (!enabled ||
        !_events.containsKey(event) ||
        !_validNumber(count) ||
        !_validNumber(quota)) {
      return;
    }
    final time = DateTime.now().millisecondsSinceEpoch;
    TeachingStorageQueue.run(() async {
      final rows = await _read();
      if (rows.length == 80) rows.removeAt(0);
      rows.add([time, event, count, quota]);
      _memory = rows;
      final key = _key;
      if (key == null || _memoryOnly) return;
      try {
        await _storage.write(key: key, value: jsonEncode(rows));
      } catch (_) {
        _memoryOnly = true;
      }
    });
  }

  Future<void> clear() => TeachingStorageQueue.run(() async {
    _memory = [];
    final key = _key;
    if (key == null) return;
    try {
      await _storage.delete(key: key);
      _memoryOnly = false;
    } catch (_) {
      _memoryOnly = true;
    }
  });

  Future<String> report() async {
    if (!enabled) return '';
    final rows = await TeachingStorageQueue.run(_read);
    if (rows.isEmpty) return '';
    const version = String.fromEnvironment('JIZHICHA_EVALUATION_BUILD');
    return [
      version.isEmpty ? '教学评价' : '教学评价 $version',
      for (final row in rows.reversed)
        '${DateTime.fromMillisecondsSinceEpoch(row[0] as int).toString().substring(0, 19)} '
            '${_events[row[1]]} [${row[1]}]'
            '${row[2] == null ? '' : ' 数量 ${row[2]}'}'
            '${row[3] == null ? '' : ' 名额 ${row[3]}'}',
    ].join('\n');
  }

  Future<void> show(BuildContext context) async {
    if (!enabled) return;
    var text = await report();
    if (!context.mounted) return;
    var copyLabel = '复制日志';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => StatefulBuilder(
        builder: (sheet, update) => SafeArea(
          top: false,
          child: SizedBox(
            height: MediaQuery.sizeOf(sheet).height * .68,
            child: Column(
              children: [
                ListTile(
                  title: const Text('诊断日志'),
                  trailing: IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(sheet),
                  ),
                ),
                Expanded(
                  child: text.isEmpty
                      ? const Center(child: Text('暂无记录'))
                      : SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: SelectableText(
                            text,
                            style: Theme.of(
                              sheet,
                            ).textTheme.bodySmall?.copyWith(height: 1.7),
                          ),
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: text.isEmpty
                            ? null
                            : () async {
                                await clear();
                                if (sheet.mounted) {
                                  update(() {
                                    text = '';
                                    copyLabel = '复制日志';
                                  });
                                }
                              },
                        child: const Text('清空'),
                      ),
                      const Spacer(),
                      FilledButton(
                        onPressed: text.isEmpty
                            ? null
                            : () async {
                                try {
                                  await Clipboard.setData(
                                    ClipboardData(text: text),
                                  );
                                  if (sheet.mounted) {
                                    update(() => copyLabel = '已复制');
                                  }
                                } on Exception {
                                  if (sheet.mounted) {
                                    update(() => copyLabel = '复制失败');
                                  }
                                }
                              },
                        child: Text(copyLabel),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
