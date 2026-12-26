import 'dart:async';

import 'package:campusos/services/agent_run.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const tools = {
    'calculate': '计算',
    'search': '检索',
    'document': '文档',
    'ask': '询问',
    'read_page': '追读',
  };
  late AgentRun run;
  var current = true;
  final requests = <AgentPlan>[];
  setUp(() {
    requests.clear();
    current = true;
    run = AgentRun('比较两份报价', tools, () => current, nativeTools: true);
  });
  Future<void> respond(AgentDecision decision) => run.planTools((plan) async {
    requests.add(plan);
    return () async => decision;
  });
  Future<void> propose(String id, String tool, String argument) =>
      respond((id: id, tool: tool, argument: argument, answer: null));
  Future<void> complete(String text) =>
      run.confirm(run.proposal!, () async => text);
  const done = (answer: '结果 4', id: null, tool: null, argument: null);

  test('a run never offers or accepts a disabled tool', () async {
    final selected = {'ask': '询问', 'calculate': '计算'};
    run = AgentRun('报价', selected, () => true, nativeTools: true);
    selected['document'] = '资料';
    await propose('call_1', 'document', '文件');
    expect(run.phase, RunPhase.paused);
    expect(requests.single.tools, ['ask', 'calculate']);
    expect(() => requests.single.tools.clear(), throwsUnsupportedError);
    await propose('call_2', 'calculate', '2+2');
    await complete('4');
    await respond(done);
    expect(requests.last.tools, ['ask', 'calculate']);
    for (final tool in ['search', 'read_page']) {
      expect(
        () => AgentRun('目标', {tool: '单项'}, () => true, nativeTools: true),
        throwsFormatException,
      );
    }
    expect(
      () => AgentRun('目标', {}, () => true, nativeTools: true),
      throwsFormatException,
    );
  });

  test(
    'native exchanges form immutable, complete pairs with original ids',
    () async {
      await run.plan((_) => fail('no protocol downgrade'));
      await propose('call_1', 'calculate', '2+2');
      expect(run.proposal!.id, 'call_1');
      expect(requests.single.calls, isEmpty);
      await complete('2+2 = 4');
      expect(requests, hasLength(1));
      await propose('call_2', 'search', '公开报价');
      final plan = requests.last;
      expect(plan.calls.single, (
        id: 'call_1',
        tool: 'calculate',
        argument: '2+2',
        result: '2+2 = 4',
      ));
      expect(() => plan.calls.clear(), throwsUnsupportedError);
      await complete('[2.1] 公开摘要');
      await propose('call_3', 'read_page', '2.1');
      await complete('公开正文');
      await respond(done);
      expect(requests.last.calls.map((c) => c.id), [
        'call_1',
        'call_2',
        'call_3',
      ]);
      expect(plan.calls, hasLength(1));
      expect(run.answer, '结果 4');
      expect(run.phase, RunPhase.done);
    },
  );

  test(
    'declines and invalid results cannot be replayed or reported as success',
    () async {
      await propose('id_1', 'document', '材料');
      final old = run.proposal!;
      run.pause(RunIssue.declined);
      expect(run.revise('只用公开资料'), isTrue);
      await propose('id_1', 'search', '关键词');
      expect(requests.last.feedback, 'declined');
      expect(requests.last.revisions, ['只用公开资料']);
      expect(run.issue, RunIssue.repeated);
      await run.confirm(old, () => fail('replay'));
      await propose('id_2', 'search', '关键词');
      await complete('${'字' * 5500} 密钥：内容');
      expect(run.issue, RunIssue.malformed);
      await respond(done);
      expect(requests.last.calls, isEmpty);
      expect(requests.last.feedback, 'malformed');
    },
  );

  test(
    'sensitive, mixed, unknown and unbound calls never become proposals',
    () async {
      for (final (tool, arg) in [
        ('search', 'https://example.org'),
        ('read_page', '1.1'),
        ('ask', '请输入验证码'),
        ('unknown', 'x'),
        ('calculate', '2+shell'),
        ('document', 'a\nb'),
      ]) {
        await propose('id_1', tool, arg);
        expect(run.issue, RunIssue.malformed);
        expect(run.proposal, isNull);
      }
      await respond((id: 'a', tool: 'ask', argument: '要求', answer: 'OK'));
      expect(run.issue, RunIssue.malformed);
      await propose('', 'ask', '条件');
      expect(run.issue, RunIssue.malformed);
      expect(run.answer, isNull);
      expect(
        () => AgentRun('目标', {'other': '其他'}, () => true, nativeTools: true),
        throwsFormatException,
      );
      await AgentRun(
        '目标',
        tools,
        () => true,
      ).planTools((_) => fail('not enabled'));
    },
  );

  test('pause and selection changes retire exact operations', () async {
    final permission = Completer<AgentOperation?>();
    final old = run.planTools((_) => permission.future);
    run.pause();
    await propose('id_1', 'calculate', '2+2');
    permission.complete(() => fail('late grant'));
    await old;
    expect(run.proposal!.id, 'id_1');
    final pending = Completer<String?>();
    final sent = run.confirm(run.proposal!, () => pending.future);
    current = false;
    pending.complete('late');
    await sent;
    expect(run.issue, RunIssue.changed);
    expect(run.results, isEmpty);
  });

  test('six large results preserve paired ids, Unicode and closeout', () async {
    run = AgentRun('目' * 1800, tools, () => true, nativeTools: true);
    run.pause();
    for (var i = 0; i < 4; i++) {
      expect(run.revise('$i${'问' * 239}'), isTrue);
    }
    for (var i = 0; i < 6; i++) {
      await propose('$i${'x' * 127}', 'document', '$i${'文' * 511}');
      await complete('😀' * 3000);
    }
    await respond(done);
    final p = requests.last;
    expect(p.finalOnly, isTrue);
    expect(p.calls, hasLength(6));
    var units = p.goal.length + p.revisions.join().length;
    for (final c in p.calls) {
      units +=
          c.id.length + c.tool.length + c.argument.length + c.result.length;
      expect(c.result, endsWith('（已截取）'));
      expect(
        c.result.runes.every((r) => r == 0x1f600 || r < 0xd800 || r > 0xdfff),
        isTrue,
      );
    }
    expect(units, lessThanOrEqualTo(8000));
    expect(run.results.first.text, '😀' * 3000);
  });
}
