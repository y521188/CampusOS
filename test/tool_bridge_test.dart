import 'dart:async';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/services/agent_run.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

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
      ('deepseek', 'deepseek-v4-flash', 'none'),
      ('openai', 'gpt-5.4', 'none'),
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
      )),
      throwsFormatException,
    );
    expect(events, isEmpty);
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
    expect(events, isEmpty);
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
