import 'dart:async';
import 'dart:convert';

import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show open, button, first, second;
import 'widget_test.dart' show tap;

void main() {
  const search = 'USE search\n相机评测';
  const goal = '比较两款相机';
  const change = '只比较价格，使用已有资料';
  final prompts = <String>[];
  final stored = <String>[];
  late ModelSession session;
  final field = find.byType(TextField).last;

  Future<void> press(WidgetTester t, String label) async {
    final target = find.text(label).last;
    await Scrollable.ensureVisible(t.element(target), alignment: .5);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Future<void> start(
    WidgetTester t,
    List<String> answers, {
    Completer<ApprovedSend?>? firstGrant,
  }) async {
    const archive = MethodChannel('org.campusos/chat-archive');
    final mock = t.binding.defaultBinaryMessenger.setMockMethodCallHandler;
    prompts.clear();
    stored.clear();
    mock(archive, (call) async {
      if (call.method == 'save') {
        stored.add(utf8.decode(call.arguments['data']));
      }
      return {'revision': ''};
    });
    addTearDown(() => mock(archive, null));
    session = ModelSession(['deepseek'], (_, q) async {
      prompts.add(q);
      if (prompts.length == 1 && firstGrant != null) return firstGrant.future;
      return () async => (answer: answers.removeAt(0), error: null);
    });
    await open(t, session);
    await t.enterText(field, goal);
    await button(t, '添加资料或工具');
    await tap(t, '连续任务');
    await button(t, '核对发送');
  }

  Future<void> add(WidgetTester t, String text) async {
    await t.enterText(field, text);
    await press(t, '核对要求');
    await press(t, '仅加入本次任务');
  }

  testWidgets(
    'reject, edit, review locally and re-authorize only on continue',
    (t) async {
      await start(t, [search, 'DONE\n待提供价格']);
      final original = t
          .widget<FilledButton>(find.widgetWithText(FilledButton, '联网搜索'))
          .onPressed!;
      await press(t, '拒绝并调整');
      await press(t, '换个方法');
      await press(t, '核对要求');
      expect(find.textContaining('不要再用'), findsOneWidget);
      await press(t, '返回修改');
      await add(t, change);
      expect(prompts, hasLength(1));
      expect(find.text(change), findsOneWidget);
      original();
      await t.pumpAndSettle();
      expect(find.text('核对并搜索'), findsNothing);
      await press(t, '核对并继续');
      expect(prompts, hasLength(2));
      expect(prompts.last, contains(change));
      expect(prompts.last, isNot(contains('相机评测')));
      expect(find.text('待提供价格'), findsOneWidget);
      expect(stored.single, isNot(contains(change)));
      await press(t, '连续任务 · 0 步');
      expect(find.text('补充要求 1'), findsOneWidget);
    },
  );

  testWidgets('keep results and discard delayed grant after pausing', (
    t,
  ) async {
    final firstGrant = Completer<ApprovedSend?>();
    var dispatched = 0;
    await start(t, ['USE calculate\n7*6', 'DONE\n完成'], firstGrant: firstGrant);
    await press(t, '暂停');
    await press(t, '补充要求');
    await add(t, change);
    await press(t, '核对并继续');
    firstGrant.complete(() async {
      dispatched++;
      return (answer: 'DONE\n旧结果', error: null);
    });
    await t.pumpAndSettle();
    expect(dispatched, 0);
    await press(t, '计算表达式');
    await press(t, '补充要求');
    await add(t, '列出计算过程');
    expect(prompts, hasLength(2));
    await press(t, '核对并继续');
    expect(prompts.last, contains(change));
    expect(prompts.last, contains('列出计算过程'));
    expect(prompts.last, contains('7*6 = 42'));
    expect(find.text('完成'), findsOneWidget);
  });

  testWidgets('cancel keeps paused, takeover preserves the original draft', (
    t,
  ) async {
    await start(t, [search]);
    await press(t, '拒绝并调整');
    await t.enterText(field, '未确认的内容');
    await press(t, '保持暂停');
    expect(find.text('已暂停'), findsOneWidget);
    expect(find.text('拒绝并调整'), findsNothing);
    await press(t, '补充要求');
    expect(t.widget<TextField>(field).controller!.text, isEmpty);
    await press(t, '停止并接管');
    expect(t.widget<TextField>(field).controller!.text, goal);
    expect(find.text('核对并继续'), findsNothing);
    expect(prompts, hasLength(1));
  });

  testWidgets('changing selection invalidates a pending edit', (t) async {
    await start(t, [search]);
    await press(t, '拒绝并调整');
    await t.enterText(field, change);
    await press(t, '核对要求');
    session
      ..selected = second
      ..selected = first;
    await press(t, '仅加入本次任务');
    expect(find.text('核对并继续'), findsNothing);
    expect(t.widget<TextField>(field).controller!.text, goal);
    expect(prompts, hasLength(1));
  });

  testWidgets('private, duplicate and oversized requests stay local', (
    t,
  ) async {
    await start(t, [search]);
    await press(t, '暂停');
    await press(t, '补充要求');
    await add(t, change);
    await press(t, '补充要求');
    for (final invalid in ['https://example.org', '长' * 241, change]) {
      await t.enterText(field, invalid);
      await t.pump();
      final next = t.widget<FilledButton>(
        find.widgetWithText(FilledButton, '核对要求'),
      );
      expect(next.onPressed, isNull);
    }
    expect(prompts, hasLength(1));
    await press(t, '停止并接管');
    expect(stored, isEmpty);
  });

  testWidgets('narrow screen can revise and decline after reaching the limit', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 568);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetViewInsets);
    await start(t, [search, 'USE calculate\n1+1']);
    await press(t, '拒绝并调整');
    t.view.viewInsets = const FakeViewPadding(bottom: 240);
    await t.pumpAndSettle();
    for (var i = 1; i <= 4; i++) {
      if (i > 1) await press(t, '补充要求');
      await add(t, '第 $i 项要求');
      t.view.resetViewInsets();
      await t.pumpAndSettle();
    }
    expect(find.text('补充要求'), findsNothing);
    await press(t, '核对并继续');
    await press(t, '拒绝此步');
    await press(t, '停止并接管');
    expect(prompts, hasLength(2));
    expect(t.takeException(), isNull);
  });
}
