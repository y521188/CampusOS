import 'package:campusos/presentation/task_inbox.dart';
import 'package:campusos/services/agent_run.dart';
import 'package:campusos/services/task_queue.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _tools = {'calculate': '计算'};
const _goal = '两台相机一共节省多少钱？';
const _other = '核算本月预算';

Future<TaskQueue> seedInbox() async {
  var rev = '';
  var writes = 0;
  List<int>? bytes;
  final queue = TaskQueue((version, data) async {
    if (version != null) {
      expect(version, rev);
      bytes = data;
      rev = (++writes).toString();
    }
    return {'revision': rev, 'data': ?bytes};
  }, _tools);
  final run = AgentRun(_goal, _tools, () => true);
  await run.plan(
    (_) async =>
        () async => 'USE calculate\n(1680-1180)*2',
  );
  await run.confirm(run.proposal!, () async => '(1680-1180)*2 = 1000');
  run.pause();
  run.revise('给出每台的差价和两台的合计。');
  await queue.track('chat-1-0', 'high', run).save();
  await queue
      .track('chat-2-0', null, AgentRun(_other, _tools, () => true))
      .save();
  return queue;
}

Future<void> pressInbox(WidgetTester t, String label) async {
  final target = find.text(label).first;
  await Scrollable.ensureVisible(t.element(target), alignment: .5);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  late TaskQueue queue;
  QueuedTask? chosen;
  var valid = true;
  Future<void> open(WidgetTester t) async {
    valid = true;
    chosen = null;
    queue = await seedInbox();
    final rows = await queue.load();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () async {
                chosen = await showTaskInbox(
                  c,
                  queue,
                  'DeepSeek · deepseek-flash',
                  'chat-1-0',
                  rows,
                  () => valid,
                );
              },
              child: const Text('打开队列'),
            ),
          ),
        ),
      ),
    );
    await pressInbox(t, '打开队列');
    await pressInbox(t, _goal);
  }

  testWidgets(
    'inspecting does not execute, choosing only returns the matching task',
    (t) async {
      await open(t);
      expect(find.textContaining('其他对话'), findsOneWidget);
      expect(find.textContaining('当前对话'), findsOneWidget);
      expect(find.text('可用工具 · 计算'), findsOneWidget);
      expect(find.textContaining('补充要求'), findsOneWidget);
      expect(find.textContaining(' = 1000'), findsOneWidget);
      expect(chosen, isNull);
      await pressInbox(t, '恢复到对话');
      expect(chosen!.goal, _goal);
      expect(await queue.load(), hasLength(2));
    },
  );

  testWidgets('narrow sheet confirms deleting one or all and supports cancel', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await open(t);
    await pressInbox(t, '删除');
    await pressInbox(t, '取消');
    expect(await queue.load(), hasLength(2));
    await pressInbox(t, '删除');
    await pressInbox(t, '确认删除');
    expect((await queue.load()).single.goal, _other);
    await pressInbox(t, '清空');
    await pressInbox(t, '确认删除');
    expect(find.text('暂无待继续的任务'), findsOneWidget);
    expect(await queue.load(), isEmpty);
    expect(chosen, isNull);
  });

  testWidgets('late confirmation cannot delete after switching account', (
    t,
  ) async {
    await open(t);
    await pressInbox(t, '删除');
    valid = false;
    await pressInbox(t, '确认删除');
    expect(await queue.load(), hasLength(2));
    expect(chosen, isNull);
  });

  testWidgets('deleted task cannot be selected from a stale sheet', (t) async {
    await open(t);
    await queue.clear();
    await pressInbox(t, '恢复到对话');
    expect(chosen, isNull);
    expect(find.textContaining('队列或账号已变化'), findsOneWidget);
    expect(find.text('恢复到对话'), findsNothing);
  });

  testWidgets('clear confirmation excludes tasks saved later', (t) async {
    await open(t);
    await pressInbox(t, '清空');
    await queue
        .track('chat-3-0', null, AgentRun('新进度', _tools, () => true))
        .save();
    await pressInbox(t, '确认删除');
    expect(find.textContaining('队列或账号已变化'), findsOneWidget);
    expect(await queue.load(), hasLength(3));
  });

  testWidgets('a stale queue cannot report a successful deletion', (t) async {
    await open(t);
    await queue.clear();
    await pressInbox(t, '删除');
    await pressInbox(t, '确认删除');
    expect(find.textContaining('队列或账号已变化'), findsOneWidget);
    expect(find.text('恢复到对话'), findsNothing);
  });
}
