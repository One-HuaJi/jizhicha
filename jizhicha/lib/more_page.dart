import 'package:flutter/material.dart';

import 'campus_map_page.dart';
import 'campus_repair.dart';
import 'fitness.dart';
import 'teaching_evaluation_page.dart';
import 'zongce_page.dart';

/// 「暂未开放」提示的节流时间窗：1.5 秒内不重复弹，避免连点堆积 SnackBar 卡顿。
DateTime? _lastComingSoonToast;

void _showComingSoon(BuildContext context) {
  final now = DateTime.now();
  if (_lastComingSoonToast != null &&
      now.difference(_lastComingSoonToast!) <
          const Duration(milliseconds: 1500)) {
    return;
  }
  _lastComingSoonToast = now;
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    const SnackBar(content: Text('暂未开放'), duration: Duration(seconds: 1)),
  );
}

class MorePage extends StatelessWidget {
  const MorePage({super.key, this.studentId = ''});

  final String studentId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    const chevron = SizedBox.square(
      dimension: 48,
      child: Icon(Icons.chevron_right),
    );
    final items = <Widget>[
      ListTile(
        leading: const Icon(Icons.fitness_center),
        title: const Text('体测计算器'),
        subtitle: const Text('国家学生体质健康标准评分'),
        trailing: chevron,
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const FitnessPage())),
      ),
      ListTile(
        leading: const Icon(Icons.assessment_outlined),
        title: const Text('综测计算器'),
        subtitle: const Text('五育加减分自评，导出 Word 自评表'),
        trailing: chevron,
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const ZongcePage())),
      ),
      TeachingEvaluationTile(studentId: studentId),
      ListTile(
        leading: const Icon(Icons.bolt_outlined),
        title: const Text('抢课'),
        subtitle: const Text('教务抢课助手'),
        trailing: SizedBox.square(
          dimension: 48,
          child: Icon(
            Icons.lock_outline,
            size: 20,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        onTap: () => _showComingSoon(context),
      ),
      ListTile(
        leading: const Icon(Icons.map_outlined),
        title: const Text('校园地图'),
        subtitle: const Text('查找地点、楼层和门牌'),
        trailing: chevron,
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const CampusMapPage())),
      ),
      const CampusRepairTile(),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('更多')),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListTileTheme.merge(
              contentPadding: const EdgeInsetsDirectional.only(
                start: 16,
                end: 4,
              ),
              horizontalTitleGap: 12,
              minLeadingWidth: 28,
              minVerticalPadding: 12,
              iconColor: colorScheme.primary,
              titleTextStyle: theme.textTheme.titleMedium?.copyWith(
                color: colorScheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
              subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  Card(
                    clipBehavior: Clip.antiAlias,
                    margin: EdgeInsets.zero,
                    elevation: 0,
                    color: colorScheme.surfaceContainerLow,
                    child: Column(
                      children: [
                        for (var i = 0; i < items.length; i++) ...[
                          if (i > 0)
                            const Divider(height: 1, indent: 56, endIndent: 16),
                          items[i],
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
