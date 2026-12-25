import 'dart:async';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/contracts/campus.dart';
import 'package:campusos/presentation/home.dart';
import 'package:campusos/presentation/work_list.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart' show menu, tap;

void main() {
  const sample = (
    id: 'one',
    campus: Campus.mooc,
    title: '本页作业',
    course: '测试课程',
    due: null,
  );
  test(
    'failed site visits preserve a partial warning without stacking',
    () async {
      var visits = 0;
      final inbox = WorkInbox(
        (_, _) async => (state: 'partial', tasks: [sample]),
        (_, _) async {
          if (++visits == 2) throw StateError('unavailable');
          return false;
        },
      );
      await inbox.read(Campus.mooc, false);
      for (var i = 0; i < 3; i++) {
        await inbox.visit();
        expect(inbox.tasks, [sample]);
        expect(inbox.notice, contains('只读到部分'));
        expect('未能打开'.allMatches(inbox.notice!), hasLength(1));
      }
    },
  );

  test(
    'a cleared read cannot restore tasks or overwrite a new source',
    () async {
      final pending = Completer<PageResult>();
      final inbox = WorkInbox(
        (c, _) => c == Campus.mooc
            ? pending.future
            : Future.value((state: 'login', tasks: <StudyTask>[])),
        (_, _) async => false,
      );
      final old = inbox.read(Campus.mooc, false);
      inbox.clear();
      await inbox.read(Campus.unipus, true);
      pending.complete((state: 'page', tasks: [sample]));
      await old;
      expect(inbox.tasks, isEmpty);
      expect(inbox.source, Campus.unipus);
      expect(inbox.notice, contains('登录'));
      expect(inbox.busy, isFalse);
    },
  );

  test('disposing the inbox during a read drops the result', () async {
    final inbox = WorkInbox(
      (_, _) async => (state: 'page', tasks: [sample]),
      (_, _) async => false,
    );
    final old = inbox.read(Campus.mooc, false);
    inbox.dispose();
    await old;
    expect(inbox.tasks, isEmpty);
  });

  testWidgets(
    'explicit page read, three recent items, demo isolation and original site',
    (t) async {
      var visited = false;
      final inbox = WorkInbox((campus, ai) async {
        expect(campus, Campus.unipus);
        expect(ai, isTrue);
        return (
          state: 'partial',
          tasks: [
            for (var i = 1; i <= 4; i++)
              (
                id: 't$i',
                campus: campus,
                title: '页面任务$i',
                course: '示例课',
                due: null,
              ),
          ],
        );
      }, (campus, ai) async => visited = ai && campus == Campus.unipus);
      await t.pumpWidget(
        WorkScope(
          notifier: inbox,
          child: CampusApp(workspace: mobileWorkspace()),
        ),
      );
      await tap(t, '连接平台');
      await tap(t, '读取作业');
      await tap(t, 'U 校园 AI 版');
      expect(find.textContaining('只读到部分'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('页面任务3'), findsOneWidget);
      expect(find.text('页面任务4'), findsNothing);
      await tap(t, '先看看');
      expect(find.text('页面任务1'), findsNothing);
      expect(inbox.tasks, isEmpty);
      expect(inbox.source, isNull);
      expect(inbox.notice, isNull);
      await tap(t, '退出演示');
      await menu(t, '作业中心');
      expect(find.text('页面任务4'), findsNothing);
      await tap(t, '读取作业');
      await tap(t, 'U 校园 AI 版');
      expect(find.text('页面任务4'), findsOneWidget);
      await tap(t, '页面任务1');
      expect(find.text('带到对话'), findsNothing);
      await t.tap(find.text('去原平台').last);
      await t.pumpAndSettle();
      expect(visited, isTrue);
      expect(inbox.tasks, isEmpty);
    },
  );

  test('login, unknown and errors cannot claim completion', () async {
    for (final status in ['login', 'unknown', 'unavailable', 'page']) {
      final inbox = WorkInbox(
        (_, _) async => (state: status, tasks: <StudyTask>[]),
        (_, _) async => false,
      );
      await inbox.read(Campus.chaoxing, false);
      expect(inbox.notice, isNot(contains('完成')));
      expect(
        inbox.notice,
        contains(switch (status) {
          'login' => '登录',
          'unavailable' => '暂时',
          _ => '未识别',
        }),
      );
    }
  });
}
