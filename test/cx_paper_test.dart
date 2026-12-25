import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/presentation/cx_paper.dart';

void main() {
  testWidgets('only selected material goes to approval, model cannot write', (
    t,
  ) async {
    const channel = MethodChannel('org.campusos/portal');
    final bus = t.binding.defaultBinaryMessenger;
    var calls = 0, sent = 0;
    bus.setMockMethodCallHandler(channel, (call) async {
      calls++;
      expect(call.arguments, {'mode': 'sheet'});
      return jsonEncode({
        'kind': 'sheet',
        'title': '练习',
        'partial': false,
        'ticket': 'a' * 36,
        'questions': [
          for (final n in [1, 2])
            {
              'number': n,
              'stem': '例题$n',
              'kind': '单选题',
              'options': ['甲', '乙'],
              'media': false,
              'images': 0,
              'formula': '',
              'answered': n == 2,
              'writable': true,
            },
        ],
      });
    });
    addTearDown(() => bus.setMockMethodCallHandler(channel, null));
    final session = ModelSession(['qwen'], (choice, prompt) async {
      expect(prompt, contains('例题1'));
      expect(prompt, isNot(contains('例题2')));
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
        child: const MaterialApp(home: CxPaper()),
      ),
    );
    await t.pumpAndSettle();
    expect(sent, 0);
    await t.tap(find.text('选择本题进行分析'));
    await t.pumpAndSettle();
    await t.tap(find.text('核对并分析 1 题'));
    await t.pumpAndSettle();
    expect(sent, 1);
    expect(find.text('理由'), findsOneWidget);
    expect(find.text('核对草稿 0 题'), findsOneWidget);
    await t.ensureVisible(find.text('已核对，加入草稿'));
    await t.pumpAndSettle();
    await t.tap(find.text('已核对，加入草稿'));
    await t.pumpAndSettle();
    await t.tap(find.text('核对草稿 1 题'));
    await t.pumpAndSettle();
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(calls, 1);
  });
}
