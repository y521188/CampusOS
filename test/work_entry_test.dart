import 'dart:async';
import 'dart:convert';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/contracts/campus.dart';
import 'package:campusos/main.dart' as app;
import 'package:campusos/presentation/home.dart';
import 'package:campusos/presentation/work_list.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart' show menu, tap;

void main() {
  const portal = MethodChannel('org.campusos/portal');
  String page(String title) => jsonEncode({
    'state': 'page',
    'items': [
      {'title': title, 'course': '本地示例课', 'due': null},
    ],
  });

  testWidgets('app entry connects page reads and drops the previous platform', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    final calls = <String>[];
    final bus =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => bus.setMockMethodCallHandler(portal, null));
    bus.setMockMethodCallHandler(portal, (call) async {
      if (call.method == 'theme') return 'system';
      calls.add(call.method);
      if (call.method == 'open') return 'closed';
      return page('仅本页可见');
    });
    await app.main();
    await t.pumpAndSettle();
    expect(calls, isEmpty);
    await tap(t, '连接平台');
    await tap(t, '读取作业');
    await tap(t, 'U 校园 AI 版');
    expect(calls, ['readPage']);
    expect(find.text('仅本页可见'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('仅显示当前页'), findsOneWidget);
    await tap(t, '查看全部');
    expect(find.text('作业中心'), findsOneWidget);
    expect(find.text('仅本页可见'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    await tap(t, '连接平台');
    await tap(t, '学习通');
    expect(calls, ['readPage', 'open']);
    expect(find.text('仅本页可见'), findsNothing);
    await t.pageBack();
    await t.pumpAndSettle();
    await menu(t, '作业中心');
    expect(find.text('仅本页可见'), findsNothing);
    expect(find.text('读取作业'), findsOneWidget);
  });

  testWidgets('a retained outer inbox cannot follow a new workspace', (
    t,
  ) async {
    var reads = 0;
    final shared = WorkInbox((campus, ai) async {
      reads++;
      return (
        state: 'page',
        tasks: [
          (id: 'one', campus: campus, title: '之前的任务', course: '测试', due: null),
        ],
      );
    }, (_, ai) async => false);
    addTearDown(shared.dispose);
    WorkScope appWithReader() => WorkScope(
      notifier: shared,
      child: CampusApp(workspace: mobileWorkspace()),
    );
    WorkInbox current() => WorkScope.of(t.element(find.byType(Home)))!;
    await t.pumpWidget(appWithReader());
    expect(current(), same(shared));
    await shared.read(Campus.chaoxing, false);
    await t.pumpAndSettle();
    await menu(t, '作业中心');
    expect(find.text('之前的任务'), findsOneWidget);
    await t.pumpWidget(appWithReader());
    await t.pumpAndSettle();
    expect(current(), isNot(same(shared)));
    expect(current().source, isNull);
    expect(current().tasks, isEmpty);
    expect(find.text('之前的任务'), findsNothing);
    expect(find.text('读取作业'), findsNothing);
    expect(reads, 1);
    expect(shared.tasks, hasLength(1));
    expect(t.takeException(), isNull);
  });

  testWidgets('replacing the workspace invalidates a pending page read', (
    t,
  ) async {
    final pending = Completer<String>();
    final bus =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => bus.setMockMethodCallHandler(portal, null));
    bus.setMockMethodCallHandler(portal, (call) => pending.future);
    final first = mobileWorkspace();
    await t.pumpWidget(CampusApp(workspace: first));
    WorkInbox inbox() => WorkScope.of(t.element(find.byType(Home)))!;
    final stale = inbox();
    final read = stale.read(Campus.mooc, false);
    expect(stale.busy, isTrue);
    await t.pumpWidget(CampusApp(workspace: mobileWorkspace()));
    expect(inbox(), isNot(same(stale)));
    pending.complete(page('旧平台结果'));
    await read;
    await t.pumpAndSettle();
    expect(inbox().source, isNull);
    expect(inbox().tasks, isEmpty);
    expect(find.text('旧平台结果'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
