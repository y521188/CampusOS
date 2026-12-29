import 'dart:async';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/presentation/home.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart' show tap;

const first = (provider: 'deepseek', model: 'one', account: null);
const second = (provider: 'deepseek', model: 'two', account: null);

Future<void> open(WidgetTester t, ModelSession session) async {
  session.selected = first;
  await t.pumpWidget(
    ModelScope(
      session: session,
      child: CampusApp(workspace: mobileWorkspace()),
    ),
  );
  await tap(t, '模型对话');
}

Future<void> button(WidgetTester t, String label) async {
  await t.tap(find.byTooltip(label));
  await t.pumpAndSettle();
}

void main() {
  final field = find.byType(TextField);
  testWidgets('new thread, draft-only history, restore and scoped model', (
    t,
  ) async {
    final sent = <String>[];
    final session = ModelSession(['deepseek'], (_, q) async {
      sent.add(q);
      return () async => (answer: '回复', error: null);
    });
    await open(t, session);
    await button(t, '历史对话');
    expect(find.text('当前模型还没有对话'), findsOneWidget);
    await t.tapAt(const Offset(1, 1));
    await t.pumpAndSettle();
    await t.enterText(field, '高数复习\n第三章');
    await button(t, '新对话');
    await button(t, '新对话');
    expect(find.textContaining('高数复习'), findsNothing);
    await t.enterText(field, '英语写作');
    await button(t, '核对发送');
    await t.enterText(field, '第二个草稿');
    await button(t, '历史对话');
    expect(find.byType(ListTile), findsNWidgets(2));
    await tap(t, '高数复习');
    expect(find.text('高数复习\n第三章'), findsOneWidget);
    expect(find.text('回复'), findsNothing);
    await button(t, '核对发送');
    expect(sent, ['英语写作', '高数复习\n第三章']);
    await button(t, '历史对话');
    await tap(t, '英语写作');
    expect(find.text('第二个草稿'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    session.selected = second;
    await tap(t, '模型对话');
    expect(find.text('第二个草稿'), findsNothing);
    expect(find.text('回复'), findsNothing);
    await t.pageBack();
    await t.pumpAndSettle();
    session.selected = first;
    await tap(t, '模型对话');
    expect(find.text('第二个草稿'), findsOneWidget);
  });

  testWidgets(
    'leaving approval cancels, reopening cannot re-use pending grant',
    (t) async {
      final grant = Completer<ApprovedSend?>();
      var calls = 0;
      await open(t, ModelSession(['deepseek'], (_, q) => grant.future));
      await t.enterText(field, '保留未授权草稿');
      await t.tap(find.byTooltip('核对发送'));
      await t.pump();
      final action = find.byWidgetPredicate(
        (w) => w is IconButton && w.tooltip == '新对话',
      );
      expect(t.widget<IconButton>(action).onPressed, isNull);
      await t.pageBack();
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      grant.complete(() async {
        calls++;
        return (answer: '过期', error: null);
      });
      await t.pumpAndSettle();
      await tap(t, '模型对话');
      expect(calls, 0);
      expect(find.text('保留未授权草稿'), findsOneWidget);
      expect(find.textContaining('未发送'), findsOneWidget);
    },
  );

  testWidgets('a pending response stays with its thread after leaving', (
    t,
  ) async {
    final reply = Completer<ModelReply>();
    await open(
      t,
      ModelSession(
        ['deepseek'],
        (_, q) async =>
            () => reply.future,
      ),
    );
    await t.enterText(field, '课程');
    await t.tap(find.byTooltip('核对发送'));
    await t.pump();
    await t.pageBack();
    await t.pumpAndSettle();
    reply.complete((answer: '已回答', error: null));
    await t.pumpAndSettle();
    await tap(t, '模型对话');
    expect(find.text('已回答'), findsOneWidget);
    expect(t.widget<TextField>(field).controller!.text, isEmpty);
    await button(t, '新对话');
    expect(find.text('已回答'), findsNothing);
  });
}
