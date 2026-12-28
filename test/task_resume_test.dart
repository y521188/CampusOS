import 'dart:async';
import 'dart:convert';

import 'package:campusos/services/agent_run.dart';
import 'package:flutter_test/flutter_test.dart';

const _tools = {
  'ask': '提问',
  'calculate': '计算',
  'search': '搜索',
  'read_page': '阅读',
};
const _calc = {'calculate': '计算'};

Future<void> _propose(AgentRun run, String tool, String value, String id) =>
    run.planTools(
      (_) async =>
          () async => (id: id, tool: tool, argument: value, answer: null),
    );

void main() {
  test(
    'plain resume retains only reviewed content, with fresh approval',
    () async {
      final run = AgentRun('比较', _tools, () => true);
      await run.plan(
        (_) async =>
            () async => 'USE read_page\nhttps://example.invalid/x',
      );
      await run.confirm(run.proposal!, () async => '摘录');
      await run.plan(
        (_) async =>
            () async => 'USE search\n未同意的内容',
      );
      final previous = run.proposal!;
      expect(run.checkpoint, throwsStateError);
      run.pause(RunIssue.declined);
      expect(run.revise('只用摘录'), isTrue);
      final data = run.checkpoint();
      expect(data, isNot(contains('example.invalid')));
      expect(data, isNot(contains('未同意')));
      final restored = AgentRun.restore(data, _tools, () => true);
      expect(restored.phase, RunPhase.paused);
      expect(restored.issue, RunIssue.declined);
      expect(restored.proposal, isNull);
      await restored.confirm(previous, () => fail('stale proposal'));
      String? preview;
      await restored.plan((prompt) async {
        preview = prompt;
        return null;
      });
      expect(preview, contains('只用摘录'));
      expect(preview, contains('摘录'));
      expect(restored.phase, RunPhase.paused);
    },
  );

  test(
    'native resume preserves exact calls and cannot broaden tools',
    () async {
      final run = AgentRun('合计', _calc, () => true, nativeTools: true);
      await _propose(run, 'calculate', '7-3', 'a');
      await run.confirm(run.proposal!, () async => '4');
      final snapshot = run.checkpoint();
      final restored = AgentRun.restore(snapshot, _tools, () => true);
      expect(restored.tools, _calc);
      expect(restored.phase, RunPhase.paused);
      AgentPlan? preview;
      await restored.planTools((plan) async {
        preview = plan;
        return null;
      });
      expect(preview!.tools, ['calculate']);
      expect(preview!.calls.single, (
        id: 'a',
        tool: 'calculate',
        argument: '7-3',
        result: '4',
      ));
      await _propose(restored, 'calculate', '7-3', 'b');
      expect(restored.issue, RunIssue.repeated);
      await _propose(restored, 'calculate', '5+2', 'a');
      expect(restored.issue, RunIssue.repeated);
      await _propose(restored, 'search', '例子', 'c');
      expect(restored.issue, RunIssue.malformed);
      expect(
        () => AgentRun.restore(snapshot, {}, () => true),
        throwsFormatException,
      );
    },
  );

  test(
    'requests survive restarts and the last step remains final-only',
    () async {
      var run = AgentRun('预算', _calc, () => true, nativeTools: true);
      var requests = 0;
      for (var i = 0; i < AgentRun.maxRequests; i++) {
        await run.planTools((plan) async {
          expect(plan.finalOnly, i == AgentRun.maxRequests - 1);
          return () async {
            requests++;
            return null;
          };
        });
        run = AgentRun.restore(run.checkpoint(), _calc, () => true);
      }
      await run.planTools((_) => fail('spent budget'));
      expect(run.issue, RunIssue.limit);
      expect(run.checkpoint, throwsStateError);
      expect(requests, AgentRun.maxRequests);
    },
  );

  test('pending and future approvals are isolated across restart', () async {
    final run = AgentRun('计算', _calc, () => true, nativeTools: true);
    final pending = Completer<AgentOperation?>();
    var revoked = 0;
    final old = run.planTools((plan) {
      plan.onCancel(() => revoked++);
      return pending.future;
    });
    expect(run.checkpoint, throwsStateError);
    run.pause();
    final resumed = AgentRun.restore(run.checkpoint(), _calc, () => false);
    pending.complete(() => fail('old approval'));
    await old;
    expect(revoked, 1);
    await resumed.planTools((_) => fail('stale identity'));
    expect(resumed.issue, RunIssue.changed);
  });

  test('rejects private fields before serializing any user text', () async {
    for (final value in [
      'Cookie abc',
      '密码是1234',
      '令牌 abc',
      'session_id=example',
    ]) {
      expect(
        AgentRun(value, _calc, () => true).checkpoint,
        throwsFormatException,
      );
      final run = AgentRun('计算', _calc, () => true, nativeTools: true);
      await _propose(run, 'calculate', '1+2', 'op');
      await run.confirm(run.proposal!, () async => value);
      expect(run.checkpoint, throwsFormatException);
    }
    final run = AgentRun('计算', _calc, () => true)..pause();
    expect(run.revise('口令 abc'), isTrue);
    expect(run.checkpoint, throwsFormatException);
  });

  test(
    'rejects malformed, unknown and inconsistent fields with a fixed error',
    () {
      final data = AgentRun('计算', _calc, () => true).checkpoint();
      final sample = jsonDecode(data) as Map;
      for (final value in [
        {'v': 2},
        {'extra': 'hidden'},
        {'tools': []},
        {
          'tools': ['read_page'],
        },
        {
          'tools': ['ask', 'ask'],
        },
        {
          'revisions': ['a', 'a'],
        },
        {
          'results': [
            {'tool': 'ask', 'text': 'a'},
          ],
        },
        {'requests': -1},
        {'requests': 99},
        {'goal': 'Cookie abc'},
      ]) {
        expect(
          () => AgentRun.restore(
            jsonEncode({...sample, ...value}),
            _tools,
            () => true,
          ),
          throwsFormatException,
        );
      }
      expect(
        () => AgentRun.restore('{"bad": "hidden"', _tools, () => true),
        throwsA(
          isA<FormatException>().having((e) => e.source, 'source', isNull),
        ),
      );
    },
  );
}
