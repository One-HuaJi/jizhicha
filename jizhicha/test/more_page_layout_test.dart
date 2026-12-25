import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/more_page.dart';
import 'package:jizhicha/theme.dart';

void main() {
  for (final width in [320.0, 1200.0]) {
    testWidgets('更多页：${width.toInt()} 宽度的图标、文字、分隔线和操作对齐', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 720);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: width < 600 ? AppTheme.light : AppTheme.dark,
          home: const MorePage(),
        ),
      );
      await tester.pumpAndSettle();
      final tiles = find.byType(ListTile);
      expect(tiles, findsNWidgets(6));
      expect(find.byType(Divider), findsNWidgets(5));
      final titleX = tester.getTopLeft(find.text('校园地图')).dx;
      for (final title in ['体测计算器', '综测计算器', '教学评价', '抢课', '报修']) {
        expect(tester.getTopLeft(find.text(title)).dx, titleX);
      }
      final trailingX = tester
          .getCenter(find.byIcon(Icons.chevron_right).first)
          .dx;
      expect(tester.getCenter(find.byIcon(Icons.lock_outline)).dx, trailingX);
      expect(tester.getCenter(find.byIcon(Icons.qr_code_2)).dx, trailingX);
      expect(tester.getSize(tiles.first).width, lessThanOrEqualTo(720));
      expect(tester.getCenter(tiles.first).dx, width / 2);
      expect(tester.takeException(), isNull);
    });
  }
}
