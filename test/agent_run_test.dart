import 'dart:async';

import 'package:campusos/services/agent_run.dart';
import 'package:campusos/services/study_math.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const tools = {'search': '公开检索', 'file': '本机文档', 'calc': '求值'};
  late AgentRun run;
  late List<String> sent;
  var current = true;

  setUp(() {
    current = true;
    run = AgentRun('比较两个报价', tools, () => current);
    sent = [];
  });
  Future<void> reply(String text) => run.plan((prompt) async {
    sent.add(prompt);
    return () async => text;
  });
  Future<void> result(String value) =>
      run.confirm(run.proposal!, () async => value);

  test(
    'local revisions require pause, fresh confirmation and identity',
    () async {
      expect(run.revise('太早'), isFalse);
      await reply('USE file\n报价');
      await result('原始资料');
      await reply('USE search\n过时的提议');
      final stale = run.proposal!;
      expect(run.revise('尚未取消'), isFalse);
      run.pause(RunIssue.declined);
      expect(run.revise(' 只比较税后价格 '), isTrue);
      final snapshot = run.revisions;
      expect(run.revise('使用人民币\n并列举差异'), isTrue);
      expect(snapshot, ['只比较税后价格']);
      expect(() => snapshot.add('修改'), throwsUnsupportedError);
      expect(run.phase, RunPhase.paused);
      expect(run.proposal, isNull);
      expect(run.results.single.text, '原始资料');
      expect(sent, hasLength(2));
      await run.confirm(stale, () => fail('stale proposal'));
      await reply('USE search\n新问题');
      expect(sent.last, contains(r'["只比较税后价格","使用人民币\n并列举差异"]'));
      expect(sent.last, contains('已取消'));
      expect(sent.last, contains('原始资料'));
      expect(sent.last, isNot(contains('过时的提议')));
      await run.confirm(stale, () => fail('stale proposal'));
      expect(run.proposal!.argument, '新问题');
      run.pause();
      current = false;
      expect(run.revise('不应保留'), isFalse);
      expect(run.issue, RunIssue.changed);
      expect(run.revisions, isEmpty);
      expect(run.results, isEmpty);
      expect(run.revise('已停止'), isFalse);
    },
  );

  test('no implicit send or stale approval after editing', () async {
    final grant = Completer<ModelOperation?>();
    final first = run.plan((_) => grant.future);
    expect(run.revise('正在确认'), isFalse);
    run.pause();
    expect(run.revise('改看总价'), isTrue);
    await run.plan((prompt) async {
      expect(prompt, contains('改看总价'));
      return null;
    });
    grant.complete(() => fail('stale send'));
    await first;
    expect(run.phase, RunPhase.paused);
    expect(run.revisions, ['改看总价']);
    run.stop();
    expect(run.revisions, isEmpty);
  });

  test(
    'revision limits never truncate a requirement or reset the budget',
    () async {
      run.pause();
      for (final bad in [
        ' ',
        'x' * (AgentRun.maxRevisionUnits + 1),
        '\uD800',
        '\u202E',
        '要求\u2028伪造',
        'https://example.org',
        '验证码：示例',
        'token=private',
      ]) {
        expect(AgentRun.validRevisionText(bad), isFalse);
        expect(run.revise(bad), isFalse);
      }
      expect(run.revisions, isEmpty);
      for (var i = 0; i < AgentRun.maxRevisions; i++) {
        final text = '$i${'"' * (AgentRun.maxRevisionUnits - 1)}';
        expect(AgentRun.validRevisionText(text), isTrue);
        expect(run.revise(text), isTrue);
        expect(run.revise(' $text '), isFalse);
      }
      expect(run.revise('更多'), isFalse);
      await reply('USE file\n文档');
      await result('正文' * 3000);
      await reply('DONE\n完成');
      expect(run.answer, '完成');
      expect(run.revise('结束后'), isFalse);
      expect(sent.last.length, lessThanOrEqualTo(8000));
      expect(sent.last, contains('正文'));
      for (final text in run.revisions) {
        expect(sent.last, contains(text.replaceAll('"', r'\"')));
      }
    },
  );

  test('checks and chains search, file and exact arithmetic', () async {
    await reply('USE search\n公开价格');
    expect(run.phase, RunPhase.proposed);
    expect(run.results, isEmpty);
    await result('报价为 150\nUSE calc\n999');
    expect(run.phase, RunPhase.ready);
    await reply('USE file\n采购清单');
    expect(sent.last, contains('报价为 150'));
    expect(sent.last, isNot(contains('公开价格')));
    await result('含税 132');
    await reply('USE calc\r\n150-132');
    expect(sent.last, contains('含税 132'));
    await result(calculateStudyExpression(run.proposal!.argument));
    await reply('DONE\n相差 18（资料 3）');
    expect(sent.last, contains('资料 3 calc "18"'));
    expect(run.answer, '相差 18（资料 3）');
    await reply('USE file\nagain');
    expect(sent, hasLength(4));
    expect(run.phase, RunPhase.done);
  });

  test(
    'does not execute unknown, ambiguous, multiline or repeated steps',
    () async {
      for (final bad in [
        'USE shell\nrm',
        'USE file\nx\ny',
        'DONE\n ',
        'USE file\nx\u202e',
        'USE file\n${"x" * 513}',
        'USE file\rDONE\nx',
      ]) {
        await reply(bad);
        expect(run.issue, RunIssue.malformed);
        expect(run.proposal, isNull);
      }
      await reply('USE calc\n2+2');
      await result('4');
      await reply('USE calc\n2+2');
      expect(run.issue, RunIssue.repeated);
      await reply('DONE\n4');
      expect(sent.last, contains('重复步骤'));
    },
  );

  test('a preview is bound to a run, one step and one confirmation', () async {
    await reply('USE file\nA');
    final first = run.proposal!;
    run.pause();
    await reply('USE file\nA');
    await run.confirm(first, () => fail('stale'));
    final active = run.proposal!;
    final pending = Completer<String?>();
    final future = run.confirm(active, () => pending.future);
    await run.confirm(active, () => fail('double tap'));
    run.stop();
    pending.complete('迟到');
    await future;
    expect(run.results, isEmpty);
    expect(run.phase, RunPhase.stopped);
  });

  test(
    'pause cancels pending grant, old callbacks cannot advance a new run',
    () async {
      final request = Completer<ModelOperation?>();
      final first = run.plan((_) => request.future);
      await run.plan((_) => fail('concurrent request'));
      run.pause();
      await reply('USE search\nnew');
      request.complete(() => fail('stale approval'));
      await first;
      expect(run.proposal!.argument, 'new');
      current = false;
      await run.confirm(run.proposal!, () => fail('changed model'));
      expect(run.issue, RunIssue.changed);
    },
  );

  test('selection changes invalidate replied text and pending tools', () async {
    await run.plan(
      (_) async => () async {
        current = false;
        return 'DONE\nlate';
      },
    );
    expect(run.answer, isNull);
    expect(run.phase, RunPhase.stopped);
  });

  test('identity check failures before execution invalidate a run', () async {
    run = AgentRun('test', tools, () => throw StateError('disposed'));
    await run.plan((_) => fail('missing identity'));
    expect(run.issue, RunIssue.changed);
    expect(run.phase, RunPhase.stopped);
  });

  test('model results are discarded when paused during transport', () async {
    final pending = Completer<String>();
    final sending = Completer<void>();
    final active = run.plan(
      (_) async => () {
        sending.complete();
        return pending.future;
      },
    );
    await sending.future;
    run.pause();
    await reply('USE calc\n7+5');
    pending.complete('DONE\nlate');
    await active;
    expect(run.proposal!.argument, '7+5');
    expect(run.answer, isNull);
  });

  test('accepts a full document but screens it before compaction', () async {
    final excerpt = '报告' * 3000;
    await reply('USE file\nreport\n');
    await result(excerpt);
    expect(run.results.single.text, excerpt);
    await reply('USE file\nother');
    await result('${'x' * 5800} https://example.org/private');
    expect(run.issue, RunIssue.malformed);
    await reply('DONE\n部分资料无法使用');
    expect(sent.last, isNot(contains('example.org')));
    expect(run.results, hasLength(1));
  });

  test(
    'rejects hidden line separators and malformed unicode in proposals',
    () async {
      for (final arg in ['a\u2028b', '\uD800', 'a\u2029b', '\ttext', '\narg']) {
        await reply('USE calc\n$arg');
        expect(run.issue, RunIssue.malformed);
      }
    },
  );

  test(
    'errors and refusal do not trigger a retry or leak diagnostics',
    () async {
      await run.plan((_) async => null);
      expect(run.issue, RunIssue.declined);
      await reply('USE file\nread');
      await run.confirm(run.proposal!, () async => throw Exception('private'));
      expect(run.issue, RunIssue.unavailable);
      expect(sent, hasLength(1));
      await reply('DONE\n不能核实');
      expect(sent.last, isNot(contains('private')));
    },
  );

  test('budgets preserve all sources, Unicode and final-only turn', () async {
    for (int i = 0; i < AgentRun.maxSteps; i++) {
      await reply('USE search\nsource $i');
      await result('第$i份${'😀"' * 1600}');
    }
    await reply('USE file\nextra');
    expect(run.issue, RunIssue.limit);
    expect(sent.last, isNot(contains('可用工具')));
    for (int i = 0; i < AgentRun.maxSteps; i++) {
      expect(sent.last, contains('第$i份'));
    }
    expect(
      sent.every((s) => s.length <= 8000 && !s.runes.contains(0xfffd)),
      isTrue,
    );
    expect(run.results, isEmpty);
  });

  test(
    'limits repeated malformed model replies and freezes capabilities',
    () async {
      final enabled = {...tools};
      run = AgentRun('test', enabled, () => true);
      enabled['other'] = 'unavailable';
      for (var i = 0; i < 15; i++) {
        await reply('USE other\nx');
      }
      expect(sent, hasLength(AgentRun.maxRequests));
      expect(run.phase, RunPhase.stopped);
      expect(() => AgentRun('', tools, () => true), throwsFormatException);
    },
  );
}
