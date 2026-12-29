import 'package:campusos/main.dart' show configuredCampusApp;
import 'package:campusos/presentation/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart' show tap;

void main() {
  testWidgets('app entry asks once and cancellation never sends', (
    tester,
  ) async {
    final bus =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const approval = MethodChannel('org.campusos/consent');
    const sender = MethodChannel('org.campusos/approved_model');
    var confirmations = 0;
    var sends = 0;
    bus.setMockMethodCallHandler(approval, (call) async {
      expect(call.arguments['question'], '连接测试');
      confirmations++;
      return null;
    });
    bus.setMockMethodCallHandler(sender, (_) async {
      sends++;
      return null;
    });
    addTearDown(() {
      bus.setMockMethodCallHandler(approval, null);
      bus.setMockMethodCallHandler(sender, null);
    });
    await tester.pumpWidget(
      configuredCampusApp(
        ValueNotifier(ThemeMode.light),
        ValueNotifier(CampusStyle.simple),
      ),
    );
    await tap(tester, '模型对话');
    await tester.enterText(find.byType(TextField), 'demo-model');
    await tap(tester, '设为默认模型');
    await tester.enterText(find.byType(TextField), '连接测试');
    await tester.tap(find.byTooltip('核对发送'));
    await tester.pumpAndSettle();
    expect(confirmations, 1);
    expect(sends, 0);
    expect(find.textContaining('未发送'), findsOneWidget);
  });
}
