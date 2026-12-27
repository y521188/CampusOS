import 'dart:async';
import 'dart:convert';

import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/presentation/next_question.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show open, button, first, second;
import 'widget_test.dart' show tap;

class _Stream {
  final result = Completer<ModelReply>();
  late ValueChanged<String> emit;
  int stops = 0;
  ApprovedStream get handle => (
    start: (onText) {
      emit = onText;
      return result.future;
    },
    stop: () => stops++,
  );
}

void main() {
  const original = '本轮问题';
  const next = '下一问仍待核对';
  final calls = <(ModelChoice, String)>[];
  final replies = <_Stream>[];
  final saved = <String>[];
  final tray = find.byType(NextQuestion);
  final field = find.byType(TextField);
  final editor = find.descendant(of: tray, matching: field);
  late ModelSession session;
  Completer<void>? gate;

  Future<void> launch(WidgetTester t) async {
    calls.clear();
    replies.clear();
    saved.clear();
    gate = null;
    const archive = MethodChannel('org.campusos/chat-archive');
    final mock = t.binding.defaultBinaryMessenger.setMockMethodCallHandler;
    mock(archive, (call) async {
      if (call.method == 'save') {
        saved.add(utf8.decode(call.arguments['data']));
      }
      return {'revision': ''};
    });
    addTearDown(() => mock(archive, null));
    session = ModelSession(
      ['deepseek'],
      (_, _) async =>
          () async => (answer: 'USE ask\n还需什么资料', error: null),
      supportsStream: (_, _) => true,
      requestStream: (choice, text, _) async {
        calls.add((choice, text));
        final r = _Stream();
        replies.add(r);
        if (gate != null) await gate!.future;
        return r.handle;
      },
    );
    await open(t, session);
    expect(tray, findsNothing);
    await t.enterText(field, original);
  }

  Future<void> advance(WidgetTester t) async {
    await t.pump();
    await t.pump(const Duration(milliseconds: 280));
  }

  Future<void> click(WidgetTester t, Finder finder) async {
    await t.tap(finder);
    await advance(t);
  }

  Future<void> start(WidgetTester t) async {
    await click(t, find.byTooltip('核对发送'));
  }

  Future<void> write(WidgetTester t, [String text = next]) async {
    await click(t, find.text('先写下一条'));
    await t.enterText(editor, text);
    await advance(t);
  }

  String draft(WidgetTester t) => t.widget<TextField>(field).controller!.text;

  testWidgets(
    'edit while streaming, transfer to draft and only send manually',
    (t) async {
      await launch(t);
      gate = Completer<void>();
      await start(t);
      expect(tray, findsNothing);
      gate!.complete();
      await advance(t);
      final request = replies.single;
      request.emit('片段');
      await advance(t);
      await write(t, '先写的内容');
      await click(t, find.byTooltip('收起下一问'));
      await click(t, find.byTooltip('编辑下一问'));
      expect(t.widget<TextField>(editor).controller!.text, '先写的内容');
      await t.enterText(editor, next);
      request.emit('完整回复');
      request.result.complete((answer: '完整回复', error: null));
      await t.pumpAndSettle();
      expect(request.stops, 0);
      expect(calls, [(first, original)]);
      expect(saved.single, isNot(contains(next)));
      expect(draft(t), next);
      expect(tray, findsNothing);
      await start(t);
      expect(calls.last.$2, contains(next));
      expect(calls, hasLength(2));
      await button(t, '停止生成');
    },
  );

  testWidgets('withdrawal never mutates the approved question', (t) async {
    await launch(t);
    await start(t);
    await write(t);
    await click(t, find.byTooltip('撤回下一问'));
    replies.single.result.complete((answer: '仅回答当前问题', error: null));
    await t.pumpAndSettle();
    expect(draft(t), isEmpty);
    expect(calls, [(first, original)]);
    expect(saved.single, isNot(contains(next)));
  });

  testWidgets(
    'stop keeps both drafts and manual insertion requires an empty editor',
    (t) async {
      await launch(t);
      await start(t);
      await write(t);
      await button(t, '停止生成');
      final stopped = replies.single;
      expect(stopped.stops, 1);
      stopped.emit('过期');
      stopped.result.complete((answer: '迟到', error: null));
      await t.pumpAndSettle();
      expect(draft(t), original);
      expect(find.text(next), findsOneWidget);
      expect(find.byTooltip('填入草稿'), findsNothing);
      await button(t, '编辑下一问');
      await t.enterText(editor, '编辑后');
      await button(t, '收起下一问');
      expect(draft(t), original);
      await t.enterText(field, '');
      await t.pumpAndSettle();
      await button(t, '填入草稿');
      expect(draft(t), '编辑后');
      expect(tray, findsNothing);
      expect(calls, hasLength(1));
      expect(saved, isEmpty);
    },
  );

  testWidgets('interrupted stream never adds the next draft to a retry', (
    t,
  ) async {
    await launch(t);
    await start(t);
    await write(t);
    replies.single.emit('部分');
    replies.single.result.completeError(StateError('offline'));
    await t.pumpAndSettle();
    expect(draft(t), original);
    expect(find.text(next), findsOneWidget);
    await t.enterText(field, '修改后重试');
    await click(t, find.text('重新核对发送'));
    expect(calls.last, (first, '修改后重试'));
    replies.last.result.complete((answer: '完成', error: null));
    await t.pumpAndSettle();
    expect(draft(t), next);
    expect(saved.single, isNot(contains(next)));
  });

  testWidgets('leaving or changing model cannot expose another thread draft', (
    t,
  ) async {
    await launch(t);
    await start(t);
    await write(t);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(replies.single.stops, 1);
    session.selected = second;
    await tap(t, '模型对话');
    expect(tray, findsNothing);
    await t.pageBack();
    await t.pumpAndSettle();
    session.selected = first;
    await tap(t, '模型对话');
    expect(find.text(next), findsOneWidget);
    await button(t, '新对话');
    expect(tray, findsNothing);
    await button(t, '历史对话');
    await tap(t, original);
    expect(draft(t), original);
    expect(find.text(next), findsOneWidget);
    expect(calls, hasLength(1));
  });

  testWidgets('tools and continuous tasks exclude the unsent next question', (
    t,
  ) async {
    await launch(t);
    await start(t);
    await write(t);
    await button(t, '停止生成');
    await button(t, '添加资料或工具');
    await t.ensureVisible(find.text('让 AI 选工具'));
    await t.pumpAndSettle();
    await tap(t, '让 AI 选工具');
    expect(tray, findsNothing);
    await button(t, '添加资料或工具');
    await t.ensureVisible(find.text('连续任务'));
    await t.pumpAndSettle();
    await tap(t, '连续任务');
    expect(tray, findsNothing);
    await button(t, '核对发送');
    expect(tray, findsNothing);
    await tap(t, '停止');
    expect(find.text(next), findsOneWidget);
    expect(draft(t), original);
  });

  testWidgets('a changed original draft wins over a late successful reply', (
    t,
  ) async {
    await launch(t);
    await start(t);
    await write(t);
    t.widget<NextQuestion>(tray).original.text = '外部更新的草稿';
    replies.single.result.complete((answer: '迟到内容', error: null));
    await t.pumpAndSettle();
    expect(draft(t), '外部更新的草稿');
    expect(find.text(next), findsOneWidget);
    expect(saved, isEmpty);
  });

  testWidgets('stale editor and response cannot affect a reselected account', (
    t,
  ) async {
    await launch(t);
    await start(t);
    await write(t);
    final stale = t.widget<NextQuestion>(tray);
    session
      ..selected = second
      ..selected = first;
    stale.save('失效编辑');
    stale.discard();
    replies.single.result.complete((answer: '迟到内容', error: null));
    await t.pumpAndSettle();
    expect(tray, findsNothing);
    expect(saved, isEmpty);
    await t.pageBack();
    await t.pumpAndSettle();
    await tap(t, '模型对话');
    expect(draft(t), original);
    expect(find.text(next), findsOneWidget);
    expect(find.text('失效编辑'), findsNothing);
  });

  testWidgets('narrow keyboard leaves stop reachable while typing', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 568);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetViewInsets);
    await launch(t);
    await start(t);
    await write(t, '第一行\n第二行\n第三行');
    t.view.viewInsets = const FakeViewPadding(bottom: 220);
    await advance(t);
    expect(find.byTooltip('停止生成').hitTestable(), findsOneWidget);
    await button(t, '停止生成');
    expect(draft(t), original);
    expect(t.takeException(), isNull);
  });
}
