import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jizhicha/app_mode.dart';
import 'package:jizhicha/auth_pages.dart';
import 'package:jizhicha/campus_navigator_page.dart';
import 'package:jizhicha/credential_store.dart';
import 'package:jizhicha/jwxt_client.dart';

void main() {
  testWidgets('账号输入可见，隐藏密码不影响字段内容', (tester) async {
    final input = TextEditingController(text: 'sample-account');
    addTearDown(input.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AuthTextField(
            controller: input,
            decoration: const InputDecoration(labelText: '测试输入'),
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    final options = tester.widget<TextField>(field);
    expect(options.obscureText, isFalse);
    expect(options.enableIMEPersonalizedLearning, isFalse);
    expect(options.enableSuggestions, isFalse);
    expect(options.autocorrect, isFalse);
    await tester.enterText(field, 'test-input');
    expect(input.text, 'test-input');
    expect(tester.takeException(), isNull);
  });

  testWidgets('选择已保存账号后正常回填，密码默认隐藏且可单独切换', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    for (final account in ['sample-a', 'sample-b']) {
      await CredentialStore.save(
        StoredAccountKind.vpn,
        username: account,
        password: 'test-$account',
      );
    }
    await tester.pumpWidget(
      const MaterialApp(
        home: VpnSetupPage(
          mode: AppMode.education,
          initialNotice: 'notice-for-sample',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('notice-for-sample'), findsOneWidget);
    await tester.tap(find.byTooltip('选择已保存账号'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('sample-a'));
    await tester.pumpAndSettle();
    final fields = tester
        .widgetList<TextField>(find.byType(TextField))
        .toList();
    expect(fields.map((f) => f.controller!.text), [
      'sample-a',
      'test-sample-a',
    ]);
    expect(fields.first.obscureText, isFalse);
    expect(fields.last.obscureText, isTrue);
    await tester.tap(find.byTooltip('显示密码'));
    await tester.pumpAndSettle();
    expect(
      tester.widgetList<TextField>(find.byType(TextField)).last.obscureText,
      isFalse,
    );
    await tester.tap(find.byTooltip('隐藏密码'));
    await tester.pumpAndSettle();
    expect(
      tester.widgetList<TextField>(find.byType(TextField)).last.obscureText,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('切后台后改密页恢复密码遮挡，不清除内容', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: EducationRequiredPasswordChangePage(
          studentId: 'demo-user',
          form: EducationPasswordChangeForm(
            action: '',
            oldPasswordField: 'old',
            newPasswordField: 'new',
            confirmPasswordField: 'confirm',
            passwordHintField: 'hint',
            hiddenFields: {},
          ),
        ),
      ),
    );

    expect(find.text('登录账号：demo-user'), findsOneWidget);
    final toggle = find.byType(SwitchListTile);
    await tester.enterText(find.byType(TextField).first, 'old-secret');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    final first = tester.widgetList<TextField>(find.byType(TextField)).first;
    expect(first.obscureText, isTrue);
    expect(first.controller!.text, 'old-secret');
  });

  testWidgets('导航展示当前账号，失败提示仍过滤会话地址', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: CampusNavigatorPage(studentId: 'demo-user')),
    );
    expect(find.text('账号：demo-user'), findsOneWidget);
    final sessionAddress = [172, 16, 0, 8].join('.');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ErrorBox(message: '连接失败：$sessionAddress')),
      ),
    );
    expect(find.textContaining(sessionAddress), findsNothing);
    expect(find.text('连接失败：<校园网地址>'), findsOneWidget);
  });
}
