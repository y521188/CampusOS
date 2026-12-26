import 'dart:async';

import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show open, button, first, second;
import 'widget_test.dart' show tap;

void main() {
  final sent = <String>[];
  Future<void> start(WidgetTester t, ModelSession session) async {
    sent.clear();
    await open(t, session);
    await t.enterText(find.byType(TextField), '算预算');
    await button(t, '添加资料或工具');
    await tap(t, '连续任务');
    await button(t, '核对发送');
  }

  ModelSession sequence(List<String> replies) =>
      ModelSession(['deepseek'], (_, text) async {
        sent.add(text);
        return () async => (answer: replies.removeAt(0), error: null);
      });

  testWidgets('review each step and finish in the same chat', (t) async {
    await start(
      t,
      sequence(['USE ask\n含税单价', 'USE calculate\n19*4', 'DONE\n共计 76 元']),
    );
    await tap(t, '请你补充');
    await t.enterText(find.byType(TextField).last, '19 元');
    await tap(t, '使用补充');
    expect(sent, hasLength(1));
    await tap(t, '核对并继续');
    expect(sent.last, contains('19 元'));
    await tap(t, '计算表达式');
    expect(sent, hasLength(2));
    await tap(t, '核对并继续');
    expect(sent.last, contains('19*4 = 76'));
    expect(find.text('共计 76 元'), findsOneWidget);
    await tap(t, '连续任务 · 2 步');
    expect(find.text('19*4 = 76'), findsOneWidget);
    expect(find.byTooltip('核对发送'), findsOneWidget);
  });

  testWidgets('a document can return from background only for local review', (
    t,
  ) async {
    final mock = t.binding.defaultBinaryMessenger.setMockMethodCallHandler;
    const docs = MethodChannel('org.campusos/documents');
    mock(
      docs,
      (call) async => call.method == 'open'
          ? {'count': 1, 'text': '报价 120', 'kind': 'TXT', 'ocr': false}
          : null,
    );
    addTearDown(() => mock(docs, null));
    await start(t, sequence(['USE document\n报价单', 'DONE\n120']));
    await tap(t, '选择本机资料');
    for (final stage in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(stage);
      await t.pump();
    }
    await t.tap(find.textContaining('使用摘录'));
    await t.pumpAndSettle();
    expect(sent, hasLength(1));
    await tap(t, '核对并继续');
    expect(sent.last, contains('报价 120'));
  });

  for (final action in ['pause', 'model', 'route', 'back']) {
    testWidgets('cancel late grant on $action', (t) async {
      final gate = Completer<void>();
      var count = 0;
      final session = ModelSession(['deepseek'], (_, _) async {
        await gate.future;
        return () async {
          count++;
          return (answer: 'DONE\n迟到', error: null);
        };
      });
      await start(t, session);
      switch (action) {
        case 'pause':
          await tap(t, '暂停');
        case 'model':
          session
            ..selected = second
            ..selected = first;
        case 'route':
          final nav = t.state<NavigatorState>(find.byType(Navigator).first);
          nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
          await t.pumpAndSettle();
          nav.pop();
        case 'back':
          await t.pageBack();
      }
      await t.pumpAndSettle();
      gate.complete();
      await t.pumpAndSettle();
      expect(count, 0);
      if (action == 'pause') {
        await tap(t, '停止并接管');
        expect(find.text('算预算'), findsOneWidget);
      }
    });
  }

  testWidgets('pause and replan without executing a stale proposal', (t) async {
    await start(t, sequence(['USE search\n相机', 'DONE\n待核对']));
    await tap(t, '暂停');
    expect(find.text('联网搜索'), findsNothing);
    await tap(t, '核对并继续');
    expect(find.text('待核对'), findsOneWidget);
  });
}
