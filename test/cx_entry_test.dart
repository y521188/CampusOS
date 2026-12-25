import 'package:campusos/presentation/design.dart';
import 'package:campusos/contracts/campus.dart' show Campus;
import 'package:campusos/presentation/work_list.dart';
import 'package:campusos/presentation/cx_entry.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/presentation/pages.dart';
import 'package:campusos/bootstrap.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('real task center opens an empty assistant without a read', (
    t,
  ) async {
    await t.pumpWidget(MaterialApp(home: TasksPage(mobileWorkspace())));
    await t.tap(find.text('学习通助手'));
    await t.pumpAndSettle();
    expect(find.text('读取待办'), findsOneWidget);
    await t.tap(find.text('读取题目'));
    await t.pumpAndSettle();
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(find.text('读取待办'), findsOneWidget);
    expect(looksLikeCxQuery('学习通今天有哪些作业？'), isTrue);
    expect(looksLikeCxQuery('请帮我讲解这道题目'), isFalse);
  });
  testWidgets('opening and leaving the assistant preserves an existing inbox', (
    t,
  ) async {
    final inbox = WorkInbox(
      (campus, _) async => (
        state: 'page',
        tasks: [
          (id: 'one', campus: campus, title: '已读取的任务', course: '例', due: null),
        ],
      ),
      (_, ai) async => false,
    );
    await inbox.read(Campus.chaoxing, false);
    await t.pumpWidget(
      WorkScope(
        notifier: inbox,
        child: StyleScope(
          notifier: ValueNotifier(CampusStyle.simple),
          child: MaterialApp(home: TasksPage(mobileWorkspace())),
        ),
      ),
    );
    await t.tap(find.text('学习通助手'));
    await t.pumpAndSettle();
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('已读取的任务'), findsOneWidget);
    expect(inbox.tasks.single.id, 'one');
  });
  testWidgets('typed query opens tool without sending to model', (t) async {
    var approvals = 0;
    final session = ModelSession(['qwen'], (_, s) async {
      approvals++;
      return null;
    })..selected = (provider: 'qwen', model: 'demo', account: null);
    await t.pumpWidget(
      ModelScope(
        session: session,
        child: MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () => modelChat(c, session),
              child: const Text('进入'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('进入'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, '请查一下学习通今天的作业');
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('核对发送'));
    await t.pumpAndSettle();
    await t.tap(find.text('在学习通助手中查看'));
    await t.pumpAndSettle();
    expect(approvals, 0);
    expect(find.text('读取课程'), findsOneWidget);
  });
}
