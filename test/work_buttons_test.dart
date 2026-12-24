import 'package:campusos/bootstrap.dart';
import 'package:campusos/contracts/campus.dart';
import 'package:campusos/presentation/home.dart';
import 'package:campusos/presentation/work_list.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart' show menu, tap;

void main() {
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
      await tap(t, '退出演示');
      await menu(t, '作业中心');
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
