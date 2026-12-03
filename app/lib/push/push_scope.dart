import 'package:flutter/widgets.dart';

import 'push_service.dart';

/// 喺 MaterialApp 之上暴露 PushService（LiveGameScreen 聽前景事件用）。
class PushScope extends InheritedWidget {
  const PushScope({super.key, required this.service, required super.child});
  final PushService service;

  static PushService? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PushScope>()?.service;

  @override
  bool updateShouldNotify(PushScope oldWidget) => service != oldWidget.service;
}
