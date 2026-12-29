import 'dart:async';

import 'package:campusos/presentation/chat_model_switch.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/presentation/model_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show button, first, open, second;
import 'widget_test.dart' show tap;

void main() {
  final field = find.byType(TextField);

  Future<void> choose(WidgetTester t) async {
    await button(t, '添加资料或工具');
    await tap(t, '切换模型');
    await t.enterText(field, 'two');
    await tap(t, '仅在本次对话使用');
  }

  testWidgets('directory selection is local, copying keeps both drafts', (
    t,
  ) async {
    final mock = t.binding.defaultBinaryMessenger.setMockMethodCallHandler;
    final calls = <String>[];
    mock(modelDirectory, (call) async {
      calls.add(call.method);
      if (call.method == 'load') {
        return {'provider': 'deepseek', 'model': 'one'};
      }
      return [
        {'id': 'two', 'name': 'Second'},
      ];
    });
    addTearDown(() => mock(modelDirectory, null));
    final session = ModelSession(['deepseek'], (_, _) => fail('auto-send'));
    await open(t, session);
    await t.enterText(field, '原稿');
    await button(t, '添加资料或工具');
    await tap(t, '切换模型');
    expect(find.text('清除上次选择'), findsNothing);
    await tap(t, '获取模型');
    await tap(t, 'Second');
    await tap(t, '仅在本次对话使用');
    await tap(t, '只切换模型');
    expect(find.text('原稿'), findsNothing);
    await t.enterText(field, '目标草稿');
    await button(t, '恢复默认模型');
    await tap(t, '取消');
    expect(find.text('目标草稿'), findsOneWidget);
    await button(t, '恢复默认模型');
    await tap(t, '只切换模型');
    expect(find.text('原稿'), findsOneWidget);
    await choose(t);
    await tap(t, '复制到新对话');
    expect(find.text('原稿'), findsOneWidget);
    await button(t, '历史对话');
    await tap(t, '目标草稿');
    expect(find.text('目标草稿'), findsOneWidget);
    expect(session.selected, first);
    expect(calls, ['load', 'list', 'load']);
    await t.pageBack();
    await t.pumpAndSettle();
    await tap(t, '模型对话');
    expect(find.text('原稿'), findsOneWidget);
  });

  testWidgets('choice epoch must remain valid through the copy prompt', (
    t,
  ) async {
    final session = ModelSession(['deepseek'], (_, _) => fail('auto-send'));
    await open(t, session);
    await t.enterText(field, '原稿');
    await choose(t);
    session
      ..selected = second
      ..selected = first;
    await tap(t, '复制到新对话');
    expect(find.byType(ChatModelChip), findsNothing);
    await t.pageBack();
    await t.pumpAndSettle();
    session.selected = second;
    await tap(t, '模型对话');
    expect(find.text('原稿'), findsNothing);
  });

  testWidgets(
    'scoped model and effort bind to requests, busy blocks switching',
    (t) async {
      final gate = Completer<ApprovedSend?>();
      final calls = <String>[];
      final session = ModelSession(
        ['deepseek'],
        (_, _) => fail('unexpected default'),
        requestWithEffort: (model, text, level) async {
          calls.add('${model.model}/$level');
          if (calls.length > 1) return gate.future;
          return () async => (answer: 'DONE\n已回答', error: null);
        },
        reasoningLevels: (_, model) => model == 'two' ? ['high'] : [],
      );
      await open(t, session);
      await choose(t);
      await button(t, '添加资料或工具');
      await tap(t, '推理强度');
      await tap(t, '高');
      await button(t, '添加资料或工具');
      await tap(t, '连续任务');
      await t.enterText(field, '比较价格');
      await button(t, '核对发送');
      expect(find.text('已回答'), findsOneWidget);
      await t.enterText(field, '再试');
      await t.tap(find.byTooltip('核对发送'));
      await t.pump();
      final chip = t.widget<ChatModelChip>(find.byType(ChatModelChip));
      expect(chip.onChange, isNull);
      expect(chip.onReset, isNull);
      session
        ..selected = second
        ..selected = first;
      gate.complete(() => fail('late grant'));
      await t.pumpAndSettle();
      expect(calls, ['two/high', 'two/high']);
      expect(find.textContaining('未发送'), findsOneWidget);
    },
  );

  testWidgets('same model, distinct account drafts', (t) async {
    await open(
      t,
      ModelSession(['deepseek', 'cloudflare'], (_, _) => fail('auto-send')),
    );
    await button(t, '添加资料或工具');
    await tap(t, '切换模型');
    await tap(t, 'DeepSeek');
    await tap(t, 'Cloudflare');
    await t.enterText(field.first, 'edge');
    await t.enterText(field.last, 'a' * 32);
    await tap(t, '仅在本次对话使用');
    await t.enterText(field, '只给原账号');
    await tap(t, 'edge');
    await t.enterText(field.last, 'b' * 32);
    await tap(t, '仅在本次对话使用');
    await tap(t, '只切换模型');
    expect(find.text('只给原账号'), findsNothing);
    await tap(t, 'edge');
    await t.enterText(field.last, 'a' * 32);
    await tap(t, '仅在本次对话使用');
    expect(find.text('只给原账号'), findsOneWidget);
  });

  testWidgets('narrow composer keeps model and send controls available', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 568);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    await open(t, ModelSession(['deepseek'], (_, _) async => null));
    await choose(t);
    expect(t.getSize(field).width, greaterThan(100));
    expect(find.byTooltip('核对发送').hitTestable(), findsOneWidget);
    await tap(t, 'two');
    expect(find.text('仅在本次对话使用'), findsOneWidget);
  });
}
