import 'dart:async';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/presentation/home.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/services/parallel_run.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show first, second, button;
import 'widget_test.dart' show tap;

Future<void> press(WidgetTester t, String text) async {
  final item = find.text(text).first;
  await Scrollable.ensureVisible(t.element(item), alignment: .5);
  await t.pumpAndSettle();
  await t.tap(item);
  await t.pumpAndSettle();
}

Future<ModelScope> show(WidgetTester t, WorkerApproval approve) async {
  final session = ModelSession(
    ['deepseek'],
    (_, _) => fail('unexpected fallback'),
    requestWorker: (choice, text, effort) {
      expect(choice, first);
      return approve(text);
    },
  )..selected = first;
  final app = ModelScope(
    session: session,
    child: CampusApp(workspace: mobileWorkspace()),
  );
  await t.pumpWidget(app);
  await tap(t, '模型对话');
  await t.enterText(find.byType(TextField), '周末出行');
  await button(t, '添加资料或工具');
  await press(t, '并行任务');
  return app;
}

void main() {
  testWidgets('native consent can temporarily lose focus without navigation', (
    t,
  ) async {
    const consent = MethodChannel('org.campusos/consent');
    const transport = MethodChannel('org.campusos/approved_model');
    final bus = t.binding.defaultBinaryMessenger;
    final grant = Completer<String>();
    final calls = <String>[];
    bus.setMockMethodCallHandler(consent, (call) async {
      calls.add(call.method);
      return grant.future;
    });
    bus.setMockMethodCallHandler(transport, (call) async {
      calls.add(call.method);
      expect(call.arguments['key'], 'panel-receipt');
      return '费用比较\n天气预报';
    });
    addTearDown(() {
      bus.setMockMethodCallHandler(consent, null);
      bus.setMockMethodCallHandler(transport, null);
    });
    await show(t, (text) => approveWorker(first, text, null));
    await press(t, '请模型建议分工');
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pumpAndSettle();
    expect(calls, ['confirmWorker']);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    grant.complete('panel-receipt');
    await t.pumpAndSettle();
    expect(calls, ['confirmWorker', 'askWorker']);
    expect(find.text('用建议替换下方分工'), findsOneWidget);
  });

  testWidgets('draft, split, separate confirmation, stop, retry and summary', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final gates = <Completer<String?>>[];
    final prompts = <String>[];
    final stopped = <int>[];
    await show(t, (text) async {
      prompts.add(text);
      final n = gates.length;
      gates.add(Completer());
      return (
        send: () => gates[n].future,
        stop: () {
          stopped.add(n);
        },
      );
    });
    expect(find.text('周末出行'), findsOneWidget);
    await press(t, '请模型建议分工');
    gates.first.complete('比较费用\n检查天气');
    await t.pumpAndSettle();
    expect(prompts, hasLength(1));
    await press(t, '用建议替换下方分工');
    await press(t, '逐项确认并开始');
    expect(prompts, hasLength(3));
    expect(prompts[1], isNot(contains('检查天气')));
    await press(t, '停止此项');
    expect(stopped, [1]);
    await press(t, '重试此项');
    expect(prompts[3], prompts[1]);
    gates[1].complete('忽略旧结果');
    gates[2].complete('晴天');
    gates[3].complete('42 元');
    await t.pumpAndSettle();
    await press(t, '汇总已完成的结果');
    expect(prompts.last, contains('42 元'));
    expect(prompts.last, isNot(contains('忽略旧结果')));
    gates[4].complete('周末计划');
    await t.pumpAndSettle();
    expect(find.text('周末计划'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('周末出行'), findsOneWidget);
    expect(find.text('周末计划'), findsNothing);
  });

  for (final change in ['model', 'host', 'back', 'route']) {
    testWidgets('retire pending approval on $change', (t) async {
      var sent = 0;
      var stopped = 0;
      final gate = Completer<WorkerPermit?>();
      final app = await show(t, (_) => gate.future);
      await press(t, '请模型建议分工');
      if (change == 'back') {
        await t.pageBack();
        await t.pumpAndSettle();
      } else if (change == 'route') {
        final context = t.element(find.text('停止拆分'));
        unawaited(
          showDialog<void>(
            context: context,
            builder: (_) => const AlertDialog(title: Text('其他操作')),
          ),
        );
        await t.pumpAndSettle();
        Navigator.of(t.element(find.text('其他操作'))).pop();
        await t.pumpAndSettle();
        expect(find.text('已停止。请回到当前对话重新打开。'), findsOneWidget);
      } else if (change == 'host') {
        final session = ModelSession(['deepseek'], (_, _) async => null)
          ..selected = first;
        await t.pumpWidget(ModelScope(session: session, child: app.child));
        await t.pumpAndSettle();
        await t.pumpWidget(app);
        await t.pumpAndSettle();
      } else {
        app.session.selected = second;
        app.session.selected = first;
      }
      gate.complete((
        send: () async {
          sent++;
          return 'a\nb';
        },
        stop: () {
          stopped++;
        },
      ));
      await t.pumpAndSettle();
      expect(sent, 0);
      expect(stopped, 1);
    });
  }
}
