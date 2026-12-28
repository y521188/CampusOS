import 'dart:async';

import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/services/parallel_run.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show first, second, button, open;
import 'parallel_panel_test.dart' show press;

void main() {
  testWidgets(
    'a completed turn starts with local checks and accepts explicit evidence',
    (t) async {
      final prompts = <String>[];
      final session = ModelSession(
        ['deepseek'],
        (_, _) async =>
            () async => (answer: '总价 42 元。', error: null),
        requestWorker: (choice, text, effort) async {
          expect(choice, first);
          prompts.add(text);
          return (
            send: () async => '[[1,"conflict",1,"合计 43 元","价格不一致"]]',
            stop: () {},
          );
        },
      );
      await open(t, session);
      await t.enterText(find.byType(TextField), '总价多少');
      await button(t, '核对发送');
      await button(t, '核验回答');
      expect(prompts, isEmpty);
      expect(find.textContaining('缺少核对资料'), findsOneWidget);
      await t.enterText(find.byType(TextField), '报价合计 43 元');
      await t.pumpAndSettle();
      expect(find.textContaining('未在资料中找到'), findsOneWidget);
      await press(t, '请模型核验');
      expect(prompts.single, contains('报价合计 43 元'));
      expect(find.text('模型发现矛盾'), findsOneWidget);
      expect(find.text('“合计 43 元”'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('总价 42 元。'), findsOneWidget);
    },
  );

  testWidgets(
    'auto check is scoped to one chat and a denial sends no model request',
    (t) async {
      var prompts = 0;
      final session = ModelSession(
        ['deepseek'],
        (_, _) async =>
            () async => (answer: '文字回答', error: null),
        requestWorker: (_, _, _) async {
          prompts++;
          return null;
        },
      );
      await open(t, session);
      await button(t, '添加资料或工具');
      await press(t, '完成后核验');
      await t.enterText(find.byType(TextField), '任务一');
      await button(t, '核对发送');
      expect(prompts, 1);
      expect(find.text('已取消本次核验。'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      await button(t, '新对话');
      await t.enterText(find.byType(TextField), '任务二');
      await button(t, '核对发送');
      expect(prompts, 1);
    },
  );

  testWidgets('task evidence is scoped to that exact completed turn', (
    t,
  ) async {
    final prompts = <String>[];
    var calls = 0;
    final session = ModelSession(
      ['deepseek'],
      (_, _) async =>
          () async => (
            answer: ++calls == 1 ? 'USE calculate\n2+2' : 'DONE\n合计为 4',
            error: null,
          ),
      requestWorker: (_, text, _) async {
        prompts.add(text);
        return (send: () async => '[[1,"agree",1,"虚构引文","支持"]]', stop: () {});
      },
    );
    await open(t, session);
    await t.enterText(find.byType(TextField), '计算合计');
    await button(t, '添加资料或工具');
    await press(t, '连续任务');
    await button(t, '核对发送');
    await press(t, '计算表达式');
    await press(t, '核对并继续');
    await button(t, '核验回答');
    await press(t, '请模型核验');
    expect(prompts.single, contains('2+2'));
    expect(find.text('未核实'), findsOneWidget);
    expect(find.text('模型判断与引文一致'), findsNothing);
  });

  testWidgets(
    'selection change retires a verifier while waiting for approval',
    (t) async {
      final permit = Completer<WorkerPermit?>();
      var sends = 0;
      final session = ModelSession(
        ['deepseek'],
        (_, _) async =>
            () async => (answer: '答复', error: null),
        requestWorker: (_, _, _) => permit.future,
      );
      await open(t, session);
      await t.enterText(find.byType(TextField), '问题');
      await button(t, '核对发送');
      await button(t, '核验回答');
      await press(t, '请模型核验');
      session.selected = second;
      session.selected = first;
      permit.complete((
        send: () async {
          sends++;
          return null;
        },
        stop: () {},
      ));
      await t.pumpAndSettle();
      expect(sends, 0);
    },
  );
}
