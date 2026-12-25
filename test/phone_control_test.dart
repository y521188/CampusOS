import 'package:campusos/presentation/phone_control.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const phone = MethodChannel('org.campusos/phone');
  testWidgets('service is opt-in and the selected apps belong to this task', (
    t,
  ) async {
    final messenger = t.binding.defaultBinaryMessenger;
    final starts = <Map<Object?, Object?>>[];
    var state = 'off';
    var current = true;
    messenger.setMockMethodCallHandler(phone, (call) async {
      switch (call.method) {
        case 'status':
          return state;
        case 'setup':
          state = 'ready';
          return true;
        case 'apps':
          return {'a.test': '课程', 'b.test': '时钟'};
        case 'start':
          starts.add(call.arguments as Map<Object?, Object?>);
          return 'cancel';
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(phone, null));
    await t.pumpWidget(
      MaterialApp(
        home: PhoneControl(
          provider: 'qwen',
          model: 'demo',
          account: null,
          draft: '打开课程',
          current: () => current,
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await t.tap(find.text('开启无障碍服务'));
    await t.pumpAndSettle();
    expect(find.text('无障碍服务已连接'), findsOneWidget);
    Future<void> select() async {
      await t.tap(find.text('允许访问的应用'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, 'a.test');
      await t.pumpAndSettle();
      expect(find.text('时钟'), findsNothing);
      await t.tap(find.text('课程'));
      await t.pumpAndSettle();
    }

    await select();
    Navigator.pop(t.element(find.text('完成')));
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await select();
    await t.tap(find.text('完成'));
    await t.pumpAndSettle();
    final launch = find.byType(FilledButton);
    await t.ensureVisible(launch);
    await t.pumpAndSettle();
    current = false;
    await t.tap(launch);
    await t.pumpAndSettle();
    expect(starts, isEmpty);
    current = true;
    await t.tap(launch);
    await t.pumpAndSettle();
    expect(starts.single, {
      'question': '打开课程',
      'apps': ['a.test'],
      'provider': 'qwen',
      'model': 'demo',
      'account': null,
    });
    expect(find.text('已取消本次授权'), findsOneWidget);
  });
}
