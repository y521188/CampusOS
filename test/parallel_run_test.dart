import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:campusos/services/parallel_run.dart';

void main() {
  const tasks = ['费用', '可行性', '可选方案'];
  bool current = true;
  late ParallelRun run;
  late List<Completer<WorkerPermit?>> approvals;
  late List<Completer<String?>> replies;
  late List<String> prompts;
  late List<int> stops;
  late List<int> starts;
  Future<WorkerPermit?> ask(String prompt) {
    prompts.add(prompt);
    approvals.add(Completer());
    replies.add(Completer());
    return approvals.last.future;
  }

  void accept(int i) {
    approvals[i].complete((
      send: () {
        starts.add(i);
        return replies[i].future;
      },
      stop: () {
        stops.add(i);
      },
    ));
  }

  Future<void> settle() => Future<void>.delayed(Duration.zero);
  setUp(() {
    current = true;
    run = ParallelRun('周末出行', tasks, () => current, () {});
    approvals = [];
    replies = [];
    prompts = [];
    stops = [];
    starts = [];
  });
  tearDown(() => run.close());

  test('planning proposes bounded plain text and does not run it', () {
    expect(ParallelRun.splitPrompt('周末出行'), contains('周末出行'));
    expect(ParallelRun.proposedTasks('费用\r\n可行性'), ['费用', '可行性']);
    expect(approvals, isEmpty);
    for (final text in ['', 'a', 'a\na ', 'a\nb\nc\nd', 'a\n验证码：测试']) {
      expect(ParallelRun.proposedTasks(text), isNull);
    }
    expect(
      () => ParallelRun('https://example.org', tasks, () => true, () {}),
      throwsFormatException,
    );
    expect(
      () => ParallelRun('目标', ['a', '\uD800'], () => true, () {}),
      throwsFormatException,
    );
    expect(() => run.tasks.add('a'), throwsUnsupportedError);
  });

  test('confirmations are serialized, three replies overlap and finish in order of choice', () async {
    final ready = run.start(ask);
    await run.start(ask);
    expect(approvals, hasLength(1));
    for (var i = 0; i < 3; i++) {
      expect(approvals, hasLength(i + 1));
      expect(prompts[i], contains(tasks[i]));
      expect(prompts[i], contains('周末出行'));
      for (final item in tasks.where((s) => s != tasks[i])) {
        expect(prompts[i], isNot(contains(item)));
      }
      accept(i);
      await settle();
    }
    await ready;
    expect(starts, [0, 1, 2]);
    expect(await run.summarize(ask), isFalse);
    replies[2].complete('高铁');
    replies[0].complete('42 元');
    replies[1].completeError(StateError('private failure'));
    await settle();
    expect(run.answer(2), '高铁');
    expect(run.phase(1), WorkerPhase.failed);
    expect(run.canSummarize, isTrue);
    final summary = run.summarize(ask);
    expect(prompts.last, contains('未完成'));
    expect(prompts.last, isNot(contains('private failure')));
    expect(prompts.last, contains('42 元'));
    await run.start(ask, index: 1);
    expect(approvals, hasLength(4));
    accept(3);
    expect(await summary, isTrue);
    replies[3].complete('预算估算');
    await settle();
    expect(run.summary, '预算估算');
    final retry = run.start(ask, index: 1);
    expect(run.summary, isNull);
    expect(prompts.last, prompts[1]);
    accept(4);
    await retry;
    replies[4].complete('可行');
    await settle();
    expect(run.answer(1), '可行');
    expect(run.answer(0), '42 元');
    expect(approvals, hasLength(5));
  });

  test(
    'stop one, retry with fresh consent and ignore the late answer',
    () async {
      final a = run.start(ask);
      accept(0);
      await settle();
      approvals[1].complete(null);
      await a;
      expect(starts, [0]);
      expect(run.phase(1), WorkerPhase.declined);
      expect(run.phase(2), WorkerPhase.ready);
      run.stop(0);
      expect(stops, [0]);
      final retry = run.start(ask, index: 0);
      accept(2);
      await retry;
      replies[2].complete('新结果');
      replies[0].complete('旧结果');
      await settle();
      expect(run.answer(0), '新结果');
      final s = run.summarize(ask);
      accept(3);
      await s;
      run.stopSummary();
      replies[3].complete('忽略');
      await settle();
      expect(run.summary, isNull);
      expect(stops, [0, 3]);
    },
  );

  test(
    'retired host cannot dispatch, close aborts siblings, no stale updates',
    () async {
      final ready = run.start(ask);
      accept(0);
      await settle();
      run.close();
      accept(1);
      await ready;
      expect(starts, [0]);
      expect(stops, [0, 1]);
      replies[0].complete('晚到');
      await settle();
      expect(run.answer(0), isNull);
      await run.start(ask);
      expect(approvals, hasLength(2));
    },
  );

  test('stopping a summary holds the slot until approval settles', () async {
    final first = run.start(ask, index: 0);
    accept(0);
    await first;
    replies[0].complete('已经完成');
    await settle();
    final pending = run.summarize(ask);
    run.stopSummary();
    expect(run.asking, isTrue);
    expect(run.summaryPhase, WorkerPhase.stopped);
    expect(await run.summarize(ask), isFalse);
    await run.start(ask, index: 1);
    expect(approvals, hasLength(2));
    accept(1);
    expect(await pending, isFalse);
    expect(starts, [0]);
    expect(stops, [1]);
    expect(run.canSummarize, isTrue);
    final retry = run.summarize(ask);
    approvals[2].completeError(StateError('interrupted'));
    expect(await retry, isFalse);
    expect(run.asking, isFalse);
    final next = run.start(ask, index: 1);
    accept(3);
    await next;
    expect(starts, [0, 3]);
  });

  test('one request cannot reopen a pending confirmation', () async {
    final worker = WorkerRequest(() => true, () {});
    final first = worker.launch('目标', ask);
    worker.stop();
    expect(await worker.launch('重试', ask), isFalse);
    expect(approvals, hasLength(1));
    accept(0);
    expect(await first, isFalse);
    expect(stops, [0]);
    expect(starts, isEmpty);
    final retry = worker.launch('再次尝试', ask);
    accept(1);
    expect(await retry, isTrue);
    worker.stop();
  });

  test('disconnected owner retires a pending grant and never sends', () async {
    final ready = run.start(ask);
    current = false;
    accept(0);
    await ready;
    expect(starts, isEmpty);
    expect(stops, [0]);
  });

  test('sensitive markers beyond excerpt limit cannot pass', () async {
    final ready = run.start(ask, index: 0);
    accept(0);
    await ready;
    replies[0].complete('${'文' * 3500} 密码：测试');
    await settle();
    await expectLater(run.summarize(ask), throwsFormatException);
    expect(prompts, hasLength(1));
  });
  test('notify can retire an approved worker before dispatch', () async {
    late WorkerRequest worker;
    worker = WorkerRequest(() => true, () {
      if (worker.phase == WorkerPhase.running) worker.stop();
    });
    final a = worker.launch('新目标', ask);
    accept(0);
    expect(await a, isFalse);
    expect(stops, [0]);
    expect(starts, isEmpty);
  });
}
