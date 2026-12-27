import 'dart:async';
import 'dart:convert';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/services/agent_run.dart';
import 'package:campusos/services/task_queue.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _chat = 'chat-111-1';
const _other = 'chat-222-2';
const _tools = {'calculate': '计算', 'ask': '询问'};

class _Storage {
  int writes = 0;
  String revision = '';
  List<int>? bytes;
  Completer<void>? beforeSave;
  Future<Map<Object?, Object?>> open(String? rev, List<int>? data) async {
    if (rev == null) return {'revision': revision, 'data': ?bytes};
    await beforeSave?.future;
    if (rev != revision || data == null) throw StateError('stale');
    bytes = data;
    revision = (++writes).toString();
    return {'revision': revision};
  }

  TaskQueue queue() => TaskQueue(open, _tools);
}

AgentRun _run([String goal = '核对总价']) =>
    AgentRun(goal, const {'calculate': '计算'}, () => true);

Future<TaskBinding> _resume(TaskQueue queue, QueuedTask item) => queue.resume(
  item,
  chat: _chat,
  effort: 'high',
  nativeTools: false,
  current: () => true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'resume reloads before taking ownership and rejects external removal',
    () async {
      final disk = _Storage();
      final queue = disk.queue();
      await queue.track(_chat, 'high', _run()).save();
      final row = (await queue.load()).single;
      final other = disk.queue();
      await other.load();
      await other.clear();
      await expectLater(_resume(queue, row), throwsStateError);
      expect(await queue.load(), isEmpty);
    },
  );

  test(
    'a full inbox does not discard older tasks and remains editable',
    () async {
      final disk = _Storage();
      final queue = disk.queue();
      for (var i = 0; i < 32; i++) {
        await queue.track(_chat, null, _run('问题 $i')).save();
      }
      await expectLater(
        queue.track(_chat, null, _run()).save(),
        throwsStateError,
      );
      final rows = await queue.load();
      expect(rows.first.goal, '问题 0');
      await queue.remove(rows.first);
      expect((await queue.load()).first.goal, '问题 1');
    },
  );
  test(
    'snapshot written in background is independent of the live run',
    () async {
      final disk = _Storage()..beforeSave = Completer();
      final queue = disk.queue();
      final run = _run();
      final binding = queue.track(_chat, 'high', run);
      final first = binding.save();
      await run.plan(
        (_) async =>
            () async => 'USE calculate\n2+3',
      );
      await run.confirm(run.proposal!, () async => '合计 5');
      run.pause();
      expect(run.revise('只需合计'), isTrue);
      final second = binding.save();
      run.stop();
      disk.beforeSave!.complete();
      await Future.wait([first, second]);
      final restarted = disk.queue();
      final row = (await restarted.load()).single;
      expect(row.id, binding.id);
      expect(row.chat, _chat);
      expect(row.effort, 'high');
      expect(row.results.single.text, '合计 5');
      expect(row.revisions, ['只需合计']);
      expect(row.tools.keys, ['calculate']);
      final next = await _resume(restarted, row);
      expect(next.run.phase, RunPhase.paused);
      expect(next.id, binding.id);
      expect(disk.writes, 2);
      await next.run.plan(
        (_) async =>
            () async => 'DONE\n完成',
      );
      await next.discard();
      expect(await disk.queue().load(), isEmpty);
    },
  );

  test(
    'rejects cross-thread, account, effort, protocol and stale owners',
    () async {
      final disk = _Storage();
      final queue = disk.queue();
      await queue.track(_chat, 'high', _run()).save();
      final task = (await queue.load()).single;
      for (final (chat, effort, native, current) in [
        (_other, 'high', false, true),
        (_chat, 'low', false, true),
        (_chat, 'high', true, true),
        (_chat, 'high', false, false),
      ]) {
        await expectLater(
          queue.resume(
            task,
            chat: chat,
            effort: effort,
            nativeTools: native,
            current: () => current,
          ),
          throwsStateError,
        );
      }
      final other = disk.queue();
      await other.load();
      await expectLater(_resume(other, task), throwsStateError);
      final prior = await _resume(queue, task);
      final latest = await _resume(queue, task);
      await prior.run.plan((_) => fail('old binding'));
      expect(prior.run.issue, RunIssue.changed);
      await prior.discard();
      expect(await queue.load(), hasLength(1));
      await latest.discard();
      expect(await queue.load(), isEmpty);
    },
  );

  test('first clear loads the queue and preserves unrelated rows', () async {
    final disk = _Storage();
    final writer = disk.queue();
    await writer.track(_chat, null, _run()).save();
    final kept = writer.track(_other, 'high', _run());
    await kept.save();
    await disk.queue().clear(chat: _chat);
    expect((await disk.queue().load()).single.id, kept.id);
    await disk.queue().clear();
    expect(await disk.queue().load(), isEmpty);
    expect(disk.writes, 4);
  });

  test('per-chat clear retires only that chat while saves wait', () async {
    final disk = _Storage()..beforeSave = Completer<void>();
    final queue = disk.queue();
    final retired = queue.track(_chat, null, _run());
    final other = queue.track(_other, null, _run());
    final clearing = queue.clear(chat: _chat);
    final blocked = expectLater(retired.save(), throwsStateError);
    final saving = other.save();
    disk.beforeSave!.complete();
    await Future.wait([clearing, blocked, saving]);
    expect((await disk.queue().load()).single.id, other.id);
    final fresh = queue.track(_chat, null, _run());
    await fresh.save();
    await expectLater(retired.save(), throwsStateError);
    expect((await queue.load()).map((r) => r.id), [other.id, fresh.id]);
    final pending = queue.track(_other, null, _run());
    await queue.clear();
    await expectLater(pending.save(), throwsStateError);
    expect(await disk.queue().load(), isEmpty);
  });

  test('stale clear requires an explicit reload before retry', () async {
    final disk = _Storage();
    final stale = disk.queue();
    await stale.load();
    await disk.queue().track(_other, null, _run()).save();
    await expectLater(stale.clear(), throwsStateError);
    await expectLater(stale.clear(), throwsStateError);
    expect(disk.writes, 1);
    expect((await stale.load()).single.chat, _other);
    await stale.clear();
    expect(await disk.queue().load(), isEmpty);
  });

  test('failed initial read retires the binding without a write', () async {
    final queue = TaskQueue((_, _) async => throw StateError('io'), _tools);
    final old = queue.track(_chat, null, _run());
    await Future<void>.delayed(Duration.zero);
    await expectLater(old.save(), throwsStateError);
  });

  test('track pins the revision before the first explicit load', () async {
    final disk = _Storage();
    final old = disk.queue().track(_chat, null, _run());
    await disk.queue().clear();
    await expectLater(old.save(), throwsStateError);
    expect(await disk.queue().load(), isEmpty);
  });

  test('reload cannot rebase a pending save across a remote clear', () async {
    final disk = _Storage();
    final queue = disk.queue();
    await queue.load();
    final old = queue.track(_chat, null, _run());
    await disk.queue().clear();
    expect(await queue.load(), isEmpty);
    await expectLater(old.save(), throwsStateError);
    expect(disk.writes, 1);
  });

  test('resume rechecks the session on read and on approval', () async {
    final disk = _Storage();
    await disk.queue().track(_chat, null, _run()).save();
    var active = true;
    var invalidate = false;
    final queue = TaskQueue((rev, data) async {
      if (invalidate) active = false;
      return disk.open(rev, data);
    }, _tools);
    final item = (await queue.load()).single;
    Future<TaskBinding> resume() => queue.resume(
      item,
      chat: _chat,
      effort: null,
      nativeTools: false,
      current: () => active,
    );
    invalidate = true;
    await expectLater(resume(), throwsStateError);
    invalidate = false;
    active = true;
    final run = (await resume()).run;
    expect(run.proposal, isNull);
    await run.plan((_) async => () async => 'USE calculate\n2+3');
    active = false;
    await run.confirm(run.proposal!, () => fail('expired session'));
    expect(run.issue, RunIssue.changed);
    expect(disk.writes, 1);
  });

  test('one writer cannot resurrect a task another engine deleted', () async {
    final disk = _Storage();
    final queue = disk.queue();
    final binding = queue.track(_chat, 'high', _run());
    await binding.save();
    final selected = (await queue.load()).single;
    final other = disk.queue();
    await other.remove((await other.load()).single);
    binding.run.pause();
    binding.run.revise('其他要求');
    await expectLater(binding.save(), throwsStateError);
    await expectLater(_resume(queue, selected), throwsStateError);
    expect(await disk.queue().load(), isEmpty);
    expect(disk.writes, 2);
  });

  test('delete, per-chat clear and full clear retire pending writes', () async {
    final disk = _Storage();
    final queue = disk.queue();
    final one = queue.track(_chat, null, _run());
    final two = queue.track(_other, null, _run());
    final three = queue.track(_chat, null, _run());
    await Future.wait([one.save(), two.save(), three.save()]);
    final rows = await queue.load();
    expect(rows.map((e) => e.id), [one.id, two.id, three.id]);
    await queue.remove(rows.last);
    expect(await queue.load(), hasLength(2));
    await queue.clear(chat: _chat);
    await expectLater(one.save(), throwsStateError);
    expect((await queue.load()).single.id, two.id);
    final pending = queue.track(_chat, null, _run());
    await queue.clear();
    await expectLater(pending.save(), throwsStateError);
    expect(await disk.queue().load(), isEmpty);
  });

  test(
    'corrupt data cannot be silently replaced or leaked in an error',
    () async {
      final disk = _Storage()
        ..revision = 'opaque'
        ..bytes = utf8.encode('{"v":1,"secret":"value"}');
      await expectLater(disk.queue().clear(), throwsFormatException);
      final queue = disk.queue();
      await expectLater(queue.load(), throwsFormatException);
      await expectLater(
        queue.track(_chat, null, _run()).save(),
        throwsFormatException,
      );
      await expectLater(queue.clear(), throwsStateError);
      await expectLater(
        queue.track(_chat, null, _run('密码为 abc')).save(),
        throwsFormatException,
      );
      expect(disk.writes, 0);
    },
  );

  test('native adapter partitions the queue without disclosing account data in the snapshot', () async {
    const channel = MethodChannel('org.campusos/chat-archive');
    final bus =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final disks = <Object?, _Storage>{};
    bus.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, anyOf('loadTasks', 'saveTasks'));
      final args = call.arguments as Map;
      final key = (args['provider'], args['model'], args['account']);
      return disks
          .putIfAbsent(key, _Storage.new)
          .open(args['revision'], args['data']);
    });
    addTearDown(() => bus.setMockMethodCallHandler(channel, null));
    TaskQueue scoped(String provider, String model, String? account) =>
        pendingTasks((
          provider: provider,
          model: model,
          account: account,
        ), _tools);
    final queue = scoped('first', 'one', 'tenant');
    await queue.track(_chat, null, _run()).save();
    expect(utf8.decode(disks.values.single.bytes!), isNot(contains('tenant')));
    expect(await scoped('other', 'one', 'tenant').load(), isEmpty);
    expect(await scoped('first', 'two', 'tenant').load(), isEmpty);
    expect(await scoped('first', 'one', null).load(), isEmpty);
    expect(await scoped('first', 'one', 'tenant').load(), hasLength(1));
  });
}
