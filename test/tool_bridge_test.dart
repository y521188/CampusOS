import 'dart:async';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/services/agent_run.dart';
import 'package:campusos/services/reasoning_options.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void _detached(void Function() cancel) {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const consent = MethodChannel('org.campusos/consent');
  const model = MethodChannel('org.campusos/approved_model');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const choice = (provider: 'deepseek', model: 'deepseek-flash', account: null);
  const whole = (
    goal: '比较报价',
    revisions: <String>[],
    feedback: null,
    calls: <AgentExchange>[],
    tools: ['ask', 'calculate', 'document', 'read_page', 'search'],
    finalOnly: false,
    onCancel: _detached,
  );
  const base = {
    'provider': 'deepseek',
    'model': 'deepseek-flash',
    'effort': 'none',
    'mode': 'agent',
    'question': '比较报价',
    'allowed': 'calculate,read_page,search',
  };
  const tools = {'read_page': '网页', 'search': '搜索', 'calculate': '计算'};
  final events = <MethodCall>[];
  var current = true;
  late AgentRun run;
  Future<AgentOperation?> prepare(AgentPlan plan) =>
      approveAgentTools(choice, plan, 'none');
  setUp(() {
    current = true;
    run = AgentRun('比较报价', tools, () => current, nativeTools: true);
    events.clear();
    messenger.setMockMethodCallHandler(consent, (call) async {
      events.add(call);
      return 'fixture-grant-${events.length}';
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(consent, null);
    messenger.setMockMethodCallHandler(model, null);
  });

  test(
    'each tool pair and the final answer require a separate explicit grant',
    () async {
      messenger.setMockMethodCallHandler(model, (call) async {
        events.add(call);
        return switch (events.length) {
          2 => {'id': 'call_1', 'name': 'search', 'value': '报价'},
          4 => {'id': 'call_2', 'name': 'calculate', 'value': '2+2'},
          6 => {'answer': '合计 4'},
          _ => throw StateError('unexpected resend'),
        };
      });
      await run.planTools(prepare);
      expect(run.proposal!.id, 'call_1');
      expect(events, hasLength(2));
      await run.confirm(run.proposal!, () async => '[1.1] 每件 2 元');
      expect(events, hasLength(2));
      run.pause();
      expect(run.revise('计算两件'), isTrue);
      await run.planTools(prepare);
      expect(run.proposal!.id, 'call_2');
      await run.confirm(run.proposal!, () async => '2+2 = 4');
      expect(events, hasLength(4));
      await run.planTools(prepare);
      expect(run.answer, '合计 4');
      expect(events, hasLength(6));
      final expected = {...base};
      for (var i = 0; i < 6; i += 2) {
        if (i == 2) {
          expected.addAll({
            'revision0': '计算两件',
            'id0': 'call_1',
            'name0': 'search',
            'value0': '报价',
            'result0': '[1.1] 每件 2 元',
          });
        }
        if (i == 4) {
          expected.addAll({
            'id1': 'call_2',
            'name1': 'calculate',
            'value1': '2+2',
            'result1': '2+2 = 4',
          });
        }
        expect(events[i].method, 'confirmAgent');
        expect(events[i].arguments, expected);
        expect(events[i + 1].method, 'ask');
        expect(events[i + 1].arguments, {
          ...expected,
          'key': 'fixture-grant-${i + 1}',
        });
      }
    },
  );

  test('only the selected model with explicit none is eligible', () async {
    expect(supportsAgentTools('deepseek', 'deepseek-flash', 'none'), isTrue);
    for (final (provider, id, level) in [
      ('deepseek', 'deepseek-flash', null),
      ('deepseek', 'deepseek-flash', 'high'),
      ('deepseek', 'deepseek-v4-flash', null),
      ('kimi', 'kimi-k2.7-code', 'none'),
      ('kimi', 'kimi-k3', 'none'),
      ('qwen', 'qwen-max', 'none'),
      ('qwen', 'qwen-plus', null),
      ('bailianPlan', 'qwen-plus', 'none'),
      ('openai', 'gpt-5.4', null),
      ('openai', 'gpt-5.4', 'low'),
      ('openai', 'gpt-5.4-pro', 'none'),
      ('openRouter', 'gpt-5.4', 'none'),
    ]) {
      expect(supportsAgentTools(provider, id, level), isFalse);
      expect(
        await approveAgentTools(
          (provider: provider, model: id, account: null),
          whole,
          level,
        ),
        isNull,
      );
    }
    expect(events, isEmpty);
    await expectLater(
      prepare((
        goal: 'x',
        revisions: [],
        feedback: null,
        calls: [],
        tools: ['search'],
        finalOnly: false,
        onCancel: _detached,
      )),
      throwsFormatException,
    );
    expect(events, isEmpty);
  });

  test('verified model pairs bind their selected model and explicit opt-out', () async {
    const channel = MethodChannel('org.campusos/approved_model');
    for (final (provider, models) in [
      ('deepseek', ['deepseek-flash', 'deepseek-v4-flash', 'deepseek-v4-pro']),
      ('kimi', ['kimi-k2.6']),
      (
        'qwen',
        [
          'qwen-plus',
          'qwen-flash',
          'qwen3.5-plus',
          'qwen3.5-flash',
          'qwen3.6-plus',
          'qwen3.6-flash',
        ],
      ),
    ]) {
      for (final model in models) {
        final active = (provider: provider, model: model, account: null);
        expect(supportsAgentTools(provider, model, 'none'), isTrue);
        expect(supportsAgentTools(provider, model, null), isFalse);
        expect(supportsAgentTools(provider, model, 'high'), isFalse);
        if (provider != 'deepseek') {
          expect(reasoningLevels(provider, model), ['none']);
          expect(supportsModelStream(provider, model), isFalse);
        }
        events.clear();
        messenger.setMockMethodCallHandler(channel, (call) async {
          events.add(call);
          return {'id': 'call1', 'name': 'calculate', 'value': '2+2'};
        });
        final op = await approveAgentTools(active, whole, 'none');
        expect((await op!())?.tool, 'calculate');
        expect(events.first.arguments['provider'], provider);
        expect(events.first.arguments['model'], model);
        expect(events.first.arguments['effort'], 'none');
        expect(events.last.arguments, {
          ...events.first.arguments as Map,
          'key': 'fixture-grant-1',
        });
        expect(await op(), isNull);
        expect(events, hasLength(2));
        events.clear();
        messenger.setMockMethodCallHandler(channel, (call) async {
          events.add(call);
          return 'ok';
        });
        final send = await approveModelWithEffort(active, '报价', 'none');
        expect((await send!()).answer, 'ok');
        final suffix = provider == 'qwen'
            ? '"enable_thinking":false'
            : '"thinking":{"type":"disabled"}';
        expect(
          events.last.arguments['body'],
          '{"model":"$model","messages":[{"role":"user","content":"报价"}],$suffix}',
        );
      }
    }
  });

  test('Responses keeps the function call id and requires another grant to return its result', () async {
    for (final id in ['gpt-5.4', 'gpt-5.4-2026-03-05']) {
      events.clear();
      run = AgentRun('计算', {'calculate': '计算'}, () => true, nativeTools: true);
      Future<AgentOperation?> approve(AgentPlan plan) => approveAgentTools(
        (provider: 'openai', model: id, account: null),
        plan,
        'none',
      );
      messenger.setMockMethodCallHandler(model, (call) async {
        events.add(call);
        return events.length == 2
            ? {'id': 'call_real', 'name': 'calculate', 'value': '2+2'}
            : {'answer': '结果 4'};
      });
      await run.planTools(approve);
      await run.confirm(run.proposal!, () async => '4');
      expect(events, hasLength(2));
      await run.planTools(approve);
      expect(events[2].arguments, {
        'provider': 'openai',
        'model': id,
        'effort': 'none',
        'mode': 'agent',
        'question': '计算',
        'allowed': 'calculate',
        'id0': 'call_real',
        'name0': 'calculate',
        'value0': '2+2',
        'result0': '4',
      });
      expect(events.last.arguments, {
        ...events[2].arguments as Map,
        'key': 'fixture-grant-3',
      });
      expect(run.answer, '结果 4');
    }
  });

  test(
    'snapshot is single use and cannot inject an unoffered operation',
    () async {
      messenger.setMockMethodCallHandler(model, (call) async {
        events.add(call);
        return {'id': 'call_3', 'name': 'ask', 'value': '补充条件'};
      });
      final tools = ['calculate'];
      final grant = (await prepare((
        goal: 'x',
        revisions: [],
        feedback: null,
        calls: [],
        tools: tools,
        finalOnly: false,
        onCancel: _detached,
      )))!;
      tools.add('ask');
      await expectLater(grant(), throwsFormatException);
      expect(await grant(), isNull);
      expect(events, hasLength(2));
      expect(events.last.arguments['allowed'], 'calculate');
      await run.planTools(prepare);
      expect(run.phase, RunPhase.paused);
      expect(run.proposal, isNull);
      expect(events, hasLength(4));
    },
  );

  test('denial, stale model and late approvals never dispatch', () async {
    messenger.setMockMethodCallHandler(consent, (_) async => null);
    messenger.setMockMethodCallHandler(model, (call) async {
      events.add(call);
      return {'answer': 'late'};
    });
    await run.planTools(prepare);
    expect(run.issue, RunIssue.declined);
    final pending = Completer<String>();
    messenger.setMockMethodCallHandler(consent, (_) => pending.future);
    final planning = run.planTools(prepare);
    current = false;
    pending.complete('fixture-receipt');
    await planning;
    expect(run.issue, RunIssue.changed);
    expect(events.single.method, 'stopAgent');
    expect(events.single.arguments, 'fixture-receipt');
  });

  test(
    'pause cancels only the live request and resume needs a new grant',
    () async {
      final sent = [Completer<void>(), Completer<void>()];
      final answers = [Completer<Object>(), Completer<Object>()];
      final cancelled = Completer<void>();
      var posts = 0;
      messenger.setMockMethodCallHandler(model, (call) async {
        events.add(call);
        if (call.method == 'stopAgent') {
          cancelled.complete();
          return null;
        }
        final i = posts++;
        sent[i].complete();
        return answers[i].future;
      });
      final first = run.planTools(prepare);
      await sent.first.future;
      run.pause();
      await cancelled.future;
      expect(events.last.arguments, 'fixture-grant-1');
      expect(run.phase, RunPhase.paused);
      expect(run.revise('核对差额'), isTrue);
      final resumed = run.planTools(prepare);
      await sent.last.future;
      expect(events.last.arguments['key'], 'fixture-grant-4');
      expect(events.last.arguments['revision0'], '核对差额');
      answers.first.complete({
        'id': 'old',
        'name': 'calculate',
        'value': '5+4',
      });
      await first;
      expect(run.phase, RunPhase.planning);
      expect(run.proposal, isNull);
      answers.last.complete({'answer': '新结果'});
      await resumed;
      expect(run.answer, '新结果');
      expect(events.map((e) => e.method), [
        'confirmAgent',
        'ask',
        'stopAgent',
        'confirmAgent',
        'ask',
      ]);
    },
  );

  test(
    'stop after resuming cannot be cleared by a late first approval',
    () async {
      final oldGrant = Completer<String>();
      final pending = Completer<Object>();
      final sent = Completer<void>();
      final stopped = <String>[];
      var first = true;
      messenger.setMockMethodCallHandler(consent, (_) async {
        if (!first) return 'new-receipt';
        first = false;
        return oldGrant.future;
      });
      messenger.setMockMethodCallHandler(model, (call) async {
        if (call.method == 'stopAgent') {
          stopped.add(call.arguments as String);
          return null;
        }
        events.add(call);
        sent.complete();
        return pending.future;
      });
      final obsolete = run.planTools(prepare);
      run.pause();
      final fresh = run.planTools(prepare);
      await sent.future;
      oldGrant.complete('old-receipt');
      await obsolete;
      expect(stopped, ['old-receipt']);
      expect(run.phase, RunPhase.planning);
      run.stop();
      run.stop();
      pending.complete({'answer': '迟到'});
      await fresh;
      expect(events.single.arguments['key'], 'new-receipt');
      expect(stopped, ['old-receipt', 'new-receipt']);
      expect(run.phase, RunPhase.stopped);
      expect(run.answer, isNull);
      expect(run.results, isEmpty);
    },
  );

  testWidgets('timeout interrupts the exact request without resending', (
    tester,
  ) async {
    final late = Completer<Object>();
    messenger.setMockMethodCallHandler(model, (call) async {
      events.add(call);
      if (call.method == 'stopAgent') return null;
      return late.future;
    });
    final pending = run.planTools(prepare);
    await tester.pump();
    expect(events.last.method, 'ask');
    await tester.pump(const Duration(seconds: 66));
    await pending;
    expect(run.issue, RunIssue.unavailable);
    expect(events.last.method, 'stopAgent');
    expect(events.last.arguments, 'fixture-grant-1');
    late.complete({'answer': 'late'});
    await tester.pump();
    expect(events, hasLength(3));
    expect(run.answer, isNull);
  });

  test('errors and malformed replies never fall back or resend', () async {
    for (final response in [
      {'id': 'a', 'value': '1'},
      {'answer': 'text', 'reasoning_content': 'hidden'},
      {'answer': 'fixture-grant-5'},
      null,
    ]) {
      messenger.setMockMethodCallHandler(model, (call) async {
        events.add(call);
        if (response == null) throw PlatformException(code: 'unavailable');
        return response;
      });
      await run.planTools(prepare);
      expect(run.phase, RunPhase.paused);
      expect(run.proposal, isNull);
      expect(run.answer, isNull);
    }
    expect(events, hasLength(8));
  });
}
