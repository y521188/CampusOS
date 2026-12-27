import 'dart:convert';

import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/services/study_context.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show button, open;
import 'widget_test.dart' show tap;

void main() {
  const archive = MethodChannel('org.campusos/chat-archive');
  const notes = ['相机预算两千元', '偏好绿茶'];
  final history = [
    (question: '喝什么', answer: '绿茶'),
    (question: '拍摄距离', answer: '三米'),
    (question: '相机重量', answer: '机身约五百克。' * 80),
  ];
  final grants = <String>[];
  final field = find.byType(TextField);
  late ModelSession session;
  bool stream = false;
  setUp(() {
    stream = false;
    grants.clear();
    session = ModelSession(
      ['deepseek'],
      (_, text) async {
        expect(stream, isFalse);
        grants.add(text);
        return null;
      },
      supportsStream: (_, _) => stream,
      requestStream: (_, text, _) async {
        expect(stream, isTrue);
        grants.add(text);
        return null;
      },
    );
    final bus =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    bus.setMockMethodCallHandler(
      archive,
      (c) async => {
        'revision': 'test',
        'data': utf8.encode(
          jsonEncode({
            'version': 1,
            'notes': notes,
            'chats': [
              {
                'id': 'chat-1',
                'effort': 'none',
                'turns': [
                  for (final entry in history.reversed) ...[
                    entry.question,
                    entry.answer,
                  ],
                ],
              },
            ],
          }),
        ),
      },
    );
    addTearDown(() => bus.setMockMethodCallHandler(archive, null));
  });

  Future<void> restore(WidgetTester t) async {
    await open(t, session);
    await button(t, '历史对话');
    await tap(t, '相机重量');
    await t.enterText(field, '相机预算');
  }

  for (final mode in [ContextMode.compact, ContextMode.relevant]) {
    testWidgets('preview matches fresh approval for $mode', (t) async {
      stream = mode == ContextMode.relevant;
      final label = stream ? '检索' : '压缩';
      await restore(t);
      await tap(t, '上下文');
      await tap(t, label);
      final plan = planContext(
        question: '相机预算',
        enabled: true,
        notes: notes,
        newestFirst: history,
        mode: mode,
      );
      expect(find.text('${plan.used} / 8000'), findsOneWidget);
      if (stream) {
        expect(find.textContaining('未匹配'), findsWidgets);
      } else {
        expect(plan.excerpts, greaterThan(0));
        expect(find.textContaining('只带摘录'), findsOneWidget);
      }
      await t.ensureVisible(find.text('查看发送原文'));
      await t.pumpAndSettle();
      await tap(t, '查看发送原文');
      expect(find.text(plan.prompt), findsOneWidget);
      await tap(t, '应用到本对话');
      expect(grants, isEmpty);
      await button(t, '核对发送');
      expect(grants.single, plan.prompt);
      await t.enterText(field, '绿茶');
      await button(t, '核对发送');
      expect(
        grants.last,
        planContext(
          question: '绿茶',
          enabled: true,
          notes: notes,
          newestFirst: history,
          mode: mode,
        ).prompt,
      );
      await button(t, '新对话');
      expect(find.text('上下文'), findsOneWidget);
      await button(t, '历史对话');
      await tap(t, '相机重量');
      expect(find.text(label), findsOneWidget);
    });
  }

  testWidgets(
    'private question excludes all sources without changing preference',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 568);
      addTearDown(t.view.reset);
      await restore(t);
      const text = '请勿保存 test@example.org';
      await t.enterText(field, text);
      await t.pump();
      expect(find.text('本轮不带记忆'), findsOneWidget);
      await tap(t, '上下文');
      expect(find.textContaining('个人信息'), findsOneWidget);
      expect(find.text('历史问答 · 0 轮'), findsOneWidget);
      expect(
        t.widget<ChoiceChip>(find.byType(ChoiceChip).last).onSelected,
        isNull,
      );
      await tap(t, '完成');
      await button(t, '核对发送');
      expect(grants.single, text);
      await t.enterText(field, '相机');
      await t.pump();
      expect(t.widget<FilterChip>(find.byType(FilterChip)).selected, isTrue);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('editing while previewing invalidates application', (t) async {
    await restore(t);
    final input = t.widget<TextField>(field).controller!;
    await tap(t, '上下文');
    await tap(t, '检索');
    input.text = '另一个问题';
    await tap(t, '应用到本对话');
    expect(find.text('上下文'), findsOneWidget);
    expect(grants, isEmpty);
  });

  testWidgets('toggling memory twice invalidates a prepared send', (t) async {
    final s = ModelSession(
      ['deepseek'],
      (_, _) async =>
          () => fail('stale'),
    );
    await open(t, s);
    final send = await s.prepareConversation(s.selected!, '旧问题');
    await tap(t, '带入记忆和最近问答');
    await tap(t, '带入记忆和最近问答');
    expect((await send!()).error, 'denied');
  });

  testWidgets('cancel does not apply, tools and continuous mode omit preview', (
    t,
  ) async {
    await restore(t);
    await tap(t, '上下文');
    await tap(t, '压缩');
    await button(t, '关闭');
    await tap(t, '带入记忆和最近问答');
    await tap(t, '上下文');
    expect(find.textContaining('记忆已关闭'), findsOneWidget);
    await tap(t, '完成');
    await button(t, '核对发送');
    expect(grants.single, '相机预算');
    for (final mode in ['让 AI 选工具', '连续任务']) {
      await button(t, '添加资料或工具');
      await tap(t, mode);
      expect(find.text('上下文'), findsNothing);
    }
  });
}
