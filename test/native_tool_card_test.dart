import 'dart:async';
import 'dart:convert';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/main.dart';
import 'package:campusos/presentation/design.dart';
import 'package:campusos/presentation/home.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/services/agent_run.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show button, second;
import 'widget_test.dart' show tap;

const choice = (provider: 'deepseek', model: 'deepseek-flash', account: null);
const goal = '计算合计';
const AgentDecision call = (
  id: 'call_1',
  tool: 'calculate',
  argument: '2+2',
  answer: null,
);
const AgentDecision done = (
  id: null,
  tool: null,
  argument: null,
  answer: '合计为 4',
);

Future<void> press(WidgetTester t, String label) async {
  final target = find.text(label).last;
  await Scrollable.ensureVisible(t.element(target), alignment: .5);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> start(
  WidgetTester t,
  ModelScope app, {
  String? level = '关闭',
  ModelChoice model = choice,
}) async {
  app.session.selected = model;
  await t.pumpWidget(app);
  await tap(t, '模型对话');
  await t.enterText(find.byType(TextField), goal);
  if (level != null) {
    await button(t, '添加资料或工具');
    await tap(t, '推理强度');
    await tap(t, level);
  }
  await button(t, '添加资料或工具');
  await press(t, '连续任务');
  await button(t, '核对发送');
}

ModelScope fixture(
  AgentPrepare prepare, {
  bool Function()? available,
  void Function(String?)? legacy,
}) {
  Future<ApprovedSend?> text(String? effort) async {
    if (legacy == null) fail('unexpected text fallback');
    legacy(effort);
    return () async => (answer: 'DONE\n原路径', error: null);
  }

  return ModelScope(
    session: ModelSession(
      ['deepseek'],
      (_, _) => text(null),
      requestWithEffort: (_, _, effort) => text(effort),
      reasoningLevels: (_, _) => ['none', 'high'],
      supportsAgentTools: (_, _, _) => available?.call() ?? true,
      requestAgentTools: (target, plan, effort) {
        expect(target, choice);
        expect(effort, 'none');
        return prepare(plan);
      },
    ),
    child: CampusApp(workspace: mobileWorkspace()),
  );
}

void main() {
  testWidgets(
    'native app binds proposals and reviewed results to separate approvals',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final grants = <Map>[], sent = <Map>[], saved = <String>[];
      void channel(String name, Future<dynamic> Function(MethodCall) handler) {
        final bus = t.binding.defaultBinaryMessenger;
        final c = MethodChannel('org.campusos/$name');
        bus.setMockMethodCallHandler(c, handler);
        addTearDown(() => bus.setMockMethodCallHandler(c, null));
      }

      channel('chat-archive', (c) async {
        if (c.method == 'save') saved.add(utf8.decode(c.arguments['data']));
        return {'revision': ''};
      });
      channel('consent', (c) async {
        expect(c.method, 'confirmAgent');
        grants.add(c.arguments);
        return 'test-receipt-${grants.length}';
      });
      channel('approved_model', (c) async {
        expect(c.method, 'ask');
        sent.add(c.arguments);
        return sent.length == 1
            ? {'id': 'call_1', 'name': 'calculate', 'value': '2+2'}
            : {'answer': '合计为 4'};
      });
      final app = configuredCampusApp(
        ValueNotifier(ThemeMode.light),
        ValueNotifier(CampusStyle.simple),
      ) as ModelScope;
      await start(t, app);
      expect(find.text('多轮工具模式'), findsOneWidget);
      expect(find.text('2+2'), findsOneWidget);
      expect(find.text('2+2 = 4'), findsNothing);
      const initial = {
        'provider': 'deepseek',
        'model': 'deepseek-flash',
        'question': goal,
        'effort': 'none',
        'mode': 'agent',
        'allowed': 'ask,calculate,document,read_page,search',
      };
      expect(grants.single, initial);
      await press(t, '计算表达式');
      expect(find.text('2+2 = 4'), findsOneWidget);
      expect(grants, hasLength(1));
      expect(sent, hasLength(1));
      expect(saved, isEmpty);
      await press(t, '核对结果并继续');
      expect(grants, hasLength(2));
      expect(grants.last, {
        ...initial,
        'id0': 'call_1',
        'name0': 'calculate',
        'value0': '2+2',
        'result0': '2+2 = 4',
      });
      expect(sent, [
        for (final (i, body) in grants.indexed)
          {...body, 'key': 'test-receipt-${i + 1}'},
      ]);
      expect(find.text('合计为 4'), findsOneWidget);
      expect(saved.single, contains('合计为 4'));
      expect(saved.single, isNot(contains('call_1')));
      expect(saved.single, isNot(contains('2+2 = 4')));
      expect(t.takeException(), isNull);
    },
  );

  for (final target in [
    (provider: 'qwen', model: 'qwen-plus', account: null),
    (provider: 'kimi', model: 'kimi-k2.6', account: null),
    (provider: 'deepseek', model: 'deepseek-v4-pro', account: null),
  ]) {
    testWidgets('uses the configured tools channel for $target', (t) async {
      final grants = <Map>[];
      final bus = t.binding.defaultBinaryMessenger;
      const archive = MethodChannel('org.campusos/chat-archive');
      bus.setMockMethodCallHandler(archive, (call) async {
        expect(call.arguments['provider'], target.provider);
        expect(call.arguments['model'], target.model);
        return {'revision': ''};
      });
      addTearDown(() => bus.setMockMethodCallHandler(archive, null));
      const consent = MethodChannel('org.campusos/consent');
      bus.setMockMethodCallHandler(consent, (call) async {
        expect(call.method, 'confirmAgent');
        grants.add(call.arguments as Map);
        return null;
      });
      addTearDown(() => bus.setMockMethodCallHandler(consent, null));
      final app = configuredCampusApp(
        ValueNotifier(ThemeMode.light),
        ValueNotifier(CampusStyle.simple),
      ) as ModelScope;
      await start(t, app, model: target);
      expect(find.text('多轮工具模式'), findsOneWidget);
      expect(grants.single['provider'], target.provider);
      expect(grants.single['model'], target.model);
      expect(grants.single['effort'], 'none');
      expect(grants.single['mode'], 'agent');
      expect(find.text('已暂停'), findsOneWidget);
      // Flush the paused task's final save while the test binding is active.
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      expect(grants, hasLength(1));
    });
  }

  for (final (level, model, available, expected) in [
    (null, choice, true, null),
    ('高', choice, true, 'high'),
    ('关闭', choice, false, 'none'),
    (
      '关闭',
      (provider: 'deepseek', model: 'unsupported', account: null),
      false,
      'none',
    ),
  ]) {
    testWidgets('keeps text route for $level $model $available', (t) async {
      final sends = <String?>[];
      await start(
        t,
        fixture(
          (_) => fail('unexpected agent'),
          available: () => available,
          legacy: sends.add,
        ),
        level: level,
        model: model,
      );
      expect(sends, [expected]);
      expect(find.text('原路径'), findsOneWidget);
      expect(find.text('多轮工具模式'), findsNothing);
    });
  }

  testWidgets('a declined proposal never falls back or automatically resends', (
    t,
  ) async {
    final plans = <AgentPlan>[];
    await start(
      t,
      fixture((plan) async {
        plans.add(plan);
        if (plans.length == 1) return null;
        return () async => done;
      }),
    );
    expect(plans, hasLength(1));
    expect(find.text('已暂停'), findsOneWidget);
    await press(t, '核对并继续');
    expect(plans, hasLength(2));
    expect(find.text('合计为 4'), findsOneWidget);
  });

  testWidgets('resuming cannot reuse a pending approval or a late proposal', (
    t,
  ) async {
    final first = Completer<AgentOperation?>();
    final lateReply = Completer<AgentDecision?>();
    var grants = 0, sends = 0;
    await start(
      t,
      fixture((_) async {
        grants++;
        if (grants == 1) return first.future;
        final index = grants;
        return () async {
          sends++;
          if (index == 2) return lateReply.future;
          return done;
        };
      }),
    );
    await press(t, '暂停');
    await press(t, '核对并继续');
    first.complete(() => fail('revoked approval'));
    await t.pumpAndSettle();
    expect(sends, 1);
    await press(t, '暂停');
    lateReply.complete(call);
    await t.pumpAndSettle();
    expect(find.text('计算表达式'), findsNothing);
    expect(grants, 2);
    await press(t, '核对并继续');
    expect(grants, 3);
    expect(sends, 2);
    expect(find.text('合计为 4'), findsOneWidget);
  });

  testWidgets('a session replacement discards an outstanding result', (
    t,
  ) async {
    var grants = 0;
    final app = fixture((_) async {
      grants++;
      return () async => call;
    });
    await start(t, app);
    await press(t, '计算表达式');
    final old = t
        .widget<FilledButton>(find.widgetWithText(FilledButton, '核对结果并继续'))
        .onPressed!;
    final replacement = ModelSession(['deepseek'], (_, _) async => null)
      ..selected = choice;
    await t.pumpWidget(ModelScope(session: replacement, child: app.child));
    await t.pumpAndSettle();
    await t.pumpWidget(app);
    await t.pumpAndSettle();
    old();
    await t.pumpAndSettle();
    expect(grants, 1);
    expect(find.text('核对结果并继续'), findsNothing);
    expect(find.text(goal), findsOneWidget);
    expect(find.text('2+2 = 4'), findsNothing);
    await button(t, '添加资料或工具');
    expect(find.text('连续任务'), findsOneWidget);
  });

  for (final change in ['pause', 'back', 'route', 'choice', 'capability']) {
    testWidgets('invalidated native approval cannot dispatch after $change', (
      t,
    ) async {
      final pending = Completer<AgentOperation?>();
      var sends = 0, approvals = 0;
      var available = true;
      final app = fixture((_) async {
        approvals++;
        return pending.future;
      }, available: () => available);
      await start(t, app);
      expect(approvals, 1);
      switch (change) {
        case 'pause':
          await press(t, '暂停');
        case 'back':
          await t.pageBack();
        case 'route':
          final nav = t.state<NavigatorState>(find.byType(Navigator).first);
          nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
          await t.pumpAndSettle();
          nav.pop();
        case 'choice':
          app.session
            ..selected = second
            ..selected = choice;
        case 'capability':
          available = false;
      }
      await t.pumpAndSettle();
      pending.complete(() async {
        sends++;
        return call;
      });
      await t.pumpAndSettle();
      expect(sends, 0);
      expect(approvals, 1);
      expect(find.text('计算表达式'), findsNothing);
    });
  }

  testWidgets('rejection removes proposal and only approved revisions follow', (
    t,
  ) async {
    final plans = <AgentPlan>[];
    await start(
      t,
      fixture((plan) async {
        plans.add(plan);
        return () async => plans.length == 1 ? call : done;
      }),
    );
    final old = t
        .widget<FilledButton>(find.widgetWithText(FilledButton, '计算表达式'))
        .onPressed!;
    await press(t, '拒绝并调整');
    await t.enterText(find.byType(TextField).last, '无需再次计算');
    await press(t, '核对要求');
    await press(t, '仅加入本次任务');
    old();
    await t.pumpAndSettle();
    expect(plans, hasLength(1));
    await press(t, '核对并继续');
    expect(plans.last.revisions, ['无需再次计算']);
    expect(plans.last.calls, isEmpty);
    expect(find.text('合计为 4'), findsOneWidget);
  });
}
