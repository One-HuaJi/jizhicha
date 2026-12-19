import 'package:flutter/widgets.dart';

/// 只在独立演示启动时挂在 Navigator 之上，不读取账号或偏好。
class DemoMode extends InheritedWidget {
  const DemoMode({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DemoMode>() != null;

  @override
  bool updateShouldNotify(DemoMode oldWidget) => false;
}
