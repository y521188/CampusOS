import 'dart:async';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/presentation/home.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart' show tap;

void main() {
  const channel = MethodChannel('org.campusos/dictation');
  final field = find.byType(TextField);
  final mic = find.byIcon(Icons.mic_none_rounded);
  late List<MethodCall> calls;
  late Completer<Map<String, String>> answer;
  late List<String> sent;
  const ok = {'status': 'ok', 'text': '第二章'};

  Future<void> launch(WidgetTester t) async {
    calls = [];
    sent = [];
    answer = Completer();
    final bus = t.binding.defaultBinaryMessenger;
    bus.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'begin' ? await answer.future : null;
    });
    addTearDown(() => bus.setMockMethodCallHandler(channel, null));
    final session = ModelSession(['deepseek'], (_, q) async {
      sent.add(q);
      return null;
    })..selected = (provider: 'deepseek', model: 'example', account: null);
    await t.pumpWidget(
      ModelScope(
        session: session,
        child: CampusApp(workspace: mobileWorkspace()),
      ),
    );
    await tap(t, '模型对话');
    await t.enterText(field, '复习');
  }

  Future<TestGesture> hold(WidgetTester t) async {
    final gesture = await t.startGesture(t.getCenter(mic));
    await t.pump(const Duration(milliseconds: 550));
    await t.pump();
    expect(calls.first.method, 'begin');
    return gesture;
  }

  testWidgets('preview only, release inserts, user edits then approves', (
    t,
  ) async {
    await launch(t);
    final gesture = await hold(t);
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('partial', {'id': calls.first.arguments, 'value': '第二'}),
      ),
      (_) {},
    );
    await t.pump();
    expect(find.text('第二'), findsOneWidget);
    final input = t.widget<TextField>(field).controller!;
    expect(input.text, '复习');
    answer.complete(ok);
    await t.pump();
    expect(input.text, '复习');
    await gesture.up();
    await t.pumpAndSettle();
    expect(input.text, '复习第二章');
    expect(sent, isEmpty);
    await t.enterText(field, '复习第三章');
    await t.tap(find.byTooltip('核对发送'));
    await t.pumpAndSettle();
    expect(sent, ['复习第三章']);
  });

  testWidgets(
    'release then receive result at caret, never replace existing text',
    (t) async {
      await launch(t);
      final input = t.widget<TextField>(field).controller!;
      input.selection = const TextSelection.collapsed(offset: 1);
      final gesture = await hold(t);
      await gesture.up();
      await t.pump();
      expect(calls.last.method, 'finish');
      expect(calls.last.arguments, calls.first.arguments);
      answer.complete(ok);
      await t.pumpAndSettle();
      expect(input.text, '复第二章习');
      expect(sent, isEmpty);
    },
  );

  for (final which in ['slide', 'background', 'leave', 'pointer']) {
    testWidgets('discard late response on $which', (t) async {
      await launch(t);
      final gesture = await hold(t);
      switch (which) {
        case 'slide':
          await gesture.moveBy(const Offset(0, -80));
          await t.pump();
          expect(find.text('松开取消'), findsOneWidget);
          await gesture.up();
        case 'background':
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await gesture.up();
        case 'leave':
          await gesture.up();
          await t.pageBack();
          await t.pumpAndSettle();
          await tap(t, '模型对话');
          await t.enterText(field, '复习');
        case 'pointer':
          await gesture.cancel();
      }
      await t.pump();
      expect(calls.last.method, 'cancel');
      answer.complete(ok);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(field).controller!.text, '复习');
      expect(sent, isEmpty);
    });
  }

  testWidgets('prompt leaves the microphone available for a fresh hold', (
    t,
  ) async {
    await launch(t);
    answer.complete({'status': 'confirm'});
    await t.longPress(mic);
    await t.pumpAndSettle();
    expect(
      t.getBottomLeft(find.text('允许后请再次按住说话')).dy,
      lessThan(t.getTopLeft(mic).dy),
    );
    answer = Completer();
    final next = await hold(t);
    expect(calls.where((c) => c.method == 'begin'), hasLength(2));
    await next.up();
    answer.complete(ok);
    await t.pumpAndSettle();
    expect(find.text('复习第二章'), findsOneWidget);
    expect(sent, isEmpty);
  });

  testWidgets('no service preserves keyboard and draft', (t) async {
    await launch(t);
    answer.complete({'status': 'unavailable'});
    await t.longPress(mic);
    await t.pumpAndSettle();
    expect(find.textContaining('请用键盘输入'), findsOneWidget);
    await t.enterText(field, '仍可输入');
    expect(find.text('仍可输入'), findsOneWidget);
    expect(sent, isEmpty);
  });
}
