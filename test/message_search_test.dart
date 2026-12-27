import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/presentation/message_search.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show open, button, first, second;
import 'widget_test.dart' show tap;

void main() {
  final field = find.byType(TextField);
  final sent = <String>[];
  Future<ModelSession> begin(WidgetTester t) async {
    sent.clear();
    final session = ModelSession(['deepseek'], (_, q) async {
      sent.add(q);
      return () async => (answer: '建议用 Camera [A] 机身', error: null);
    });
    await open(t, session);
    await t.enterText(field, 'camera 怎么选');
    await button(t, '核对发送');
    await t.enterText(field, '旧草稿');
    await button(t, '历史对话');
    await button(t, '查找当前对话');
    return session;
  }

  Future<void> search(WidgetTester t, String text) async {
    await t.enterText(field.last, text);
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpAndSettle();
  }

  testWidgets('filter, locate and append only selected text without sending', (
    t,
  ) async {
    await begin(t);
    await search(t, 'camera');
    expect(find.text('找到 2 条消息'), findsOneWidget);
    await tap(t, '回答');
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpAndSettle();
    expect(find.text('第 1 轮 · 提问'), findsNothing);
    await tap(t, '第 1 轮 · 回答');
    final editor = t.widget<TextField>(field.last).controller!;
    expect(editor.selection.textInside(editor.text), 'Camera');
    editor.selection = const TextSelection(baseOffset: 4, extentOffset: 14);
    await t.pump();
    await tap(t, '引用选中文字');
    expect(
      t.widget<TextField>(field).controller!.text,
      '旧草稿\n\n> 第 1 轮 · 回答\n> Camera [A]\n',
    );
    expect(sent, hasLength(1));
    await button(t, '新对话');
    await button(t, '历史对话');
    expect(find.byTooltip('查找当前对话'), findsNothing);
  });
  testWidgets('literal brackets, empty results and cancelled navigation', (
    t,
  ) async {
    await begin(t);
    await search(t, '旧草稿');
    expect(find.text('没有找到匹配的消息'), findsOneWidget);
    await search(t, '[a]');
    await tap(t, '第 1 轮 · 回答');
    await t.pageBack();
    await t.pumpAndSettle();
    await button(t, '清除查找');
    expect(find.text('第 1 轮 · 回答'), findsNothing);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(t.widget<TextField>(field).controller!.text, '旧草稿');
    expect(sent, hasLength(1));
  });
  testWidgets('reject stale selection even after restoring original model', (
    t,
  ) async {
    final session = await begin(t);
    await search(t, '[A]');
    await tap(t, '第 1 轮 · 回答');
    session.selected = second;
    session.selected = first;
    await tap(t, '引用选中文字');
    expect(t.widget<TextField>(field).controller!.text, '旧草稿');
  });
  testWidgets('bound results, cancel stale scans and guard draft budget', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 580);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () => findChatMessage(
                c,
                List.filled(124, (question: '相机', answer: '相机')),
                1,
              ),
              child: const Text('查找'),
            ),
          ),
        ),
      ),
    );
    await tap(t, '查找');
    await t.enterText(field, '旧词');
    await search(t, '相机');
    expect(find.textContaining('只显示最近 100 条'), findsOneWidget);
    await tap(t, '第 124 轮 · 提问');
    expect(
      t
          .widget<FilledButton>(find.widgetWithText(FilledButton, '引用选中文字'))
          .onPressed,
      isNull,
    );
  });
}
