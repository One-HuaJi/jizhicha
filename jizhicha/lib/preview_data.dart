import 'academic_calendar.dart';

/// 完全独立的示例数据。即便只替换姓名，真实上课时间与科目组合也能辨认个人。
abstract final class PreviewData {
  static const term = AcademicCalendar.latestTerm;

  static List<Map<String, String>> get courses {
    const lessons = [
      (1, 1, '高等数学', '教学楼'),
      (3, 1, '大学英语', '外语楼'),
      (5, 1, '数据结构', '实验楼'),
      (1, 2, '艺术设计', '艺术楼'),
      (2, 2, '大学物理', '理科楼'),
      (4, 2, '高等数学', '教学楼'),
      (5, 2, '体育', '运动场'),
      (2, 3, '数据结构', '实验楼'),
      (3, 3, '摄影基础', '艺术楼'),
      (4, 3, '大学英语', '外语楼'),
      (1, 4, '大学物理', '理科楼'),
      (3, 4, '程序设计', '实验楼'),
      (5, 4, '音乐鉴赏', '艺术楼'),
      (2, 5, '电影赏析', '报告厅'),
      (4, 5, '阅读与写作', '图书馆'),
    ];
    String lesson(int n) => n.toString().padLeft(2, '0');
    return [
      for (final (day, slot, title, room) in lessons)
        {
          'day': '周${'一二三四五'[day - 1]}',
          'time':
              '第${'一二三四五'[slot - 1]}大节 (${lesson(slot * 2 - 1)},${lesson(slot * 2)}小节)',
          'name': title,
          'teacher': '示例教师',
          'room': room,
          'weeks': slot == 4 ? '2-20(双周)' : '1-20(周)',
        },
    ];
  }

  static List<Map<String, String>> get grades => [
    for (final (name, id, score, gpa) in [
      ('高等数学', '01', '89', '3.9'),
      ('大学英语', '02', '82', '3.2'),
      ('数据结构', '03', '91', '4.1'),
      ('艺术设计', '04', '76', '2.6'),
    ])
      {
        'term': term,
        'course': name,
        'code': 'DEMO-$id',
        'credit': '2',
        'courseType': '必修',
        'grade': score,
        'gpa': gpa,
      },
  ];
}
