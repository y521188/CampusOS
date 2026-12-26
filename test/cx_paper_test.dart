import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/presentation/cx_paper.dart';

void main() {
  exercise(false);
  exercise(true);
}

void exercise(bool prior) {
  testWidgets('draft never writes, prior answers $prior', (t) async {
    const channel = MethodChannel('org.campusos/portal');
    final bus = t.binding.defaultBinaryMessenger;
    var calls = 0, sent = 0;
    bus.setMockMethodCallHandler(channel, (call) async {
      calls++;
      expect(call.arguments, {'mode': 'sheet'});
      return jsonEncode({
        'kind': 'sheet',
        'title': calls < 3 ? '练习' : '练习二',
        'partial': calls == 2,
        'ticket': 'a' * 36,
        'questions': [
          for (final n in [1, 2, 3])
            {
              'number': n,
              'stem': '例题$n',
              'kind': '单选题',
              'options': ['甲', '乙'],
              'media': n == 3,
              'images': 0,
              'formula': '',
              'answered': prior && n == 2,
              'writable': true,
            },
        ],
      });
    });
    addTearDown(() => bus.setMockMethodCallHandler(channel, null));
    final session = ModelSession(['qwen'], (choice, prompt) async {
      expect(prompt, contains('例题1'));
      expect(prompt, isNot(contains('例题2')));
      expect(prompt, isNot(contains('例题3')));
      expect(prompt, isNot(contains('a' * 36)));
      return () async {
        sent++;
        return (
          answer: '[{"id":1,"answer":"A","explanation":"理由"}]',
          error: null,
        );
      };
    })..selected = (provider: 'qwen', model: 'test', account: null);
    await t.pumpWidget(
      ModelScope(
        session: session,
        child: const MaterialApp(home: CxPaper(expected: '练习')),
      ),
    );
    await t.pumpAndSettle();
    expect(sent, 0);
    await t.tap(prior ? find.text('全选分析') : find.text('选择本题进行分析').first);
    await t.pumpAndSettle();
    await t.tap(find.text('核对并分析 1 题'));
    await t.pumpAndSettle();
    expect(sent, 1);
    expect(find.text('理由'), findsOneWidget);
    expect(find.text('核对草稿 0 题'), findsOneWidget);
    await t.ensureVisible(find.text('已核对，加入草稿').first);
    await t.pumpAndSettle();
    await t.tap(find.text('已核对，加入草稿').first);
    await t.pumpAndSettle();
    await t.tap(find.text('核对草稿 1 题'));
    await t.pumpAndSettle();
    expect(find.textContaining('在原网页手动勾选'), findsOneWidget);
    expect(find.textContaining('不代填、保存或提交'), findsOneWidget);
    if (prior) {
      expect(find.textContaining('本页已有作答'), findsOneWidget);
      expect(find.text('去原网页核对'), findsNothing);
    } else {
      expect(find.text('去原网页核对'), findsOneWidget);
      expect(find.textContaining('只读比对'), findsOneWidget);
    }
    expect(find.textContaining('第 1 题   A'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('第 2 题'),
      ),
      findsNothing,
    );
    expect(calls, 1);
    await t.tap(find.text(prior ? '关闭' : '取消'));
    await t.pumpAndSettle();
    expect(calls, 1);
    await t.drag(find.byType(ListView), const Offset(0, 900));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '仅属于第一次读取的材料');
    await t.tap(find.byTooltip('重新打开原网页'));
    await t.pumpAndSettle();
    expect(
      t.widget<TextButton>(find.widgetWithText(TextButton, '全选分析')).onPressed,
      isNull,
    );
    expect(
      t.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    await t.tap(find.byTooltip('重新打开原网页'));
    await t.pumpAndSettle();
    expect(find.textContaining('与所选待办标题不同'), findsOneWidget);
    expect(find.text('例题1'), findsNothing);
    expect(find.text('核对草稿 0 题'), findsNothing);
    expect(sent, 1);
  });
}
