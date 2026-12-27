import 'dart:async';
import 'dart:convert';

import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show button, first, open, second;
import 'widget_test.dart' show tap;

class _Request {
  late ValueChanged<String> emit;
  final result = Completer<ModelReply>();
  int stops = 0;
  int starts = 0;
  ApprovedStream get handle => (
    start: (update) {
      starts++;
      emit = update;
      return result.future;
    },
    stop: () => stops++,
  );
}

void main() {
  final field = find.byType(TextField);
  final calls = <(String, String?)>[];
  final requests = <_Request>[];
  late ModelSession session;
  bool cancel = false;

  setUp(() {
    calls.clear();
    requests.clear();
    cancel = false;
    session = ModelSession(
      ['deepseek'],
      (_, _) => fail('unexpected fallback'),
      requestWithEffort: (_, _, _) => fail('unexpected fallback'),
      reasoningLevels: (_, _) => ['high'],
      supportsStream: (_, model) => model == 'one',
      requestStream: (choice, text, effort) async {
        expect(choice, first);
        calls.add((text, effort));
        if (cancel) return null;
        requests.add(_Request());
        return requests.last.handle;
      },
    );
  });

  Future<void> send(WidgetTester t, String text) async {
    await t.enterText(field, text);
    await t.tap(find.byTooltip('核对发送'));
    await t.pump();
    await t.pump();
  }

  testWidgets('invalid input is not a partial reply', (t) async {
    await open(t, session);
    await send(t, '检查输入');
    requests.single.result.complete((answer: null, error: 'invalid'));
    await t.pumpAndSettle();
    expect(find.textContaining('请检查模型'), findsOneWidget);
    expect(find.textContaining('未完成'), findsNothing);
  });

  testWidgets(
    'stop, edit and approve again exclude partials and ignore late updates',
    (t) async {
      const archive = MethodChannel('org.campusos/chat-archive');
      final bus = t.binding.defaultBinaryMessenger;
      final saves = <String>[];
      bus.setMockMethodCallHandler(archive, (call) async {
        if (call.method == 'save') {
          saves.add(utf8.decode(call.arguments['data'] as List<int>));
        }
        return {'revision': ''};
      });
      addTearDown(() => bus.setMockMethodCallHandler(archive, null));
      await open(t, session);
      await button(t, '添加资料或工具');
      await tap(t, '推理强度');
      await tap(t, '高');
      await send(t, '第一次提问');
      final firstRun = requests.single;
      firstRun.emit('部');
      await t.pump();
      firstRun.emit('部分回答');
      await t.pump();
      expect(find.text('部分回答'), findsOneWidget);
      expect(t.widget<TextField>(field).readOnly, isTrue);
      expect(calls.single, ('第一次提问', 'high'));
      await button(t, '停止生成');
      expect(firstRun.stops, 1);
      expect(find.text('已停止 · 未完成'), findsOneWidget);
      expect(t.widget<TextField>(field).controller!.text, '第一次提问');
      expect(saves, isEmpty);
      await t.enterText(field, '改过的问题');
      cancel = true;
      await tap(t, '重新核对发送');
      expect(calls.last, ('改过的问题', 'high'));
      expect(requests, hasLength(1));
      expect(find.text('部分回答'), findsOneWidget);
      cancel = false;
      await t.tap(find.text('重新核对发送'));
      await t.pump();
      await t.pump();
      expect(calls, hasLength(3));
      expect(calls.last, ('改过的问题', 'high'));
      final retry = requests.last;
      expect(retry.starts, 1);
      retry.emit('新的内容');
      firstRun.emit('迟到');
      firstRun.result.complete((answer: '不应保存', error: null));
      await t.pump();
      expect(find.byTooltip('停止生成'), findsOneWidget);
      expect(find.text('新的内容'), findsOneWidget);
      expect(saves, isEmpty);
      retry.result.complete((answer: '完整内容', error: null));
      await t.pumpAndSettle();
      expect(saves.single, contains('完整内容'));
      expect(saves.single, isNot(contains('部分回答')));
      expect(find.text('完整内容'), findsOneWidget);
      await send(t, '下一轮');
      expect(calls.last.$1, contains('完整内容'));
      expect(calls.last.$1, isNot(contains('部分回答')));
      await button(t, '停止生成');
    },
  );

  testWidgets('revoked choice invalidates a pending stream before dispatch', (
    t,
  ) async {
    final approval = Completer<ApprovedStream?>();
    final request = _Request();
    final waiting = ModelSession(
      ['deepseek'],
      (_, _) => fail('fallback'),
      supportsStream: (_, _) => true,
      requestStream: (_, _, _) => approval.future,
    );
    await open(t, waiting);
    await send(t, '核对前');
    waiting.selected = second;
    waiting.selected = first;
    approval.complete(request.handle);
    await t.pumpAndSettle();
    expect(request.starts, 0);
    expect(request.stops, 1);
    expect(find.textContaining('未发送'), findsOneWidget);
  });

  testWidgets(
    'leaving stops the active stream and keeps draft in the same thread',
    (t) async {
      await open(t, session);
      await send(t, '原问题');
      final request = requests.single;
      request.emit('可见片段');
      await t.pump();
      await t.pageBack();
      await t.pumpAndSettle();
      expect(request.stops, 1);
      request.result.complete((answer: '迟到内容', error: null));
      await tap(t, '模型对话');
      expect(find.text('可见片段'), findsOneWidget);
      expect(find.text('迟到内容'), findsNothing);
      expect(calls, hasLength(1));
    },
  );

  testWidgets(
    'stream failure after partial output never automatically resends',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 568);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      await open(t, session);
      await send(t, '问题');
      final request = requests.single;
      request.emit('开头');
      request.result.completeError(StateError('private cause'));
      await t.pumpAndSettle();
      expect(find.text('回答中断 · 未完成'), findsOneWidget);
      expect(find.text('开头'), findsOneWidget);
      expect(find.textContaining('private cause'), findsNothing);
      expect(calls, hasLength(1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('unavailable streaming uses the ordinary approval once', (
    t,
  ) async {
    final prompts = <String>[];
    await open(
      t,
      ModelSession(
        ['deepseek'],
        (_, text) async {
          prompts.add(text);
          return () async => (answer: '非流式', error: null);
        },
        supportsStream: (_, _) => false,
        requestStream: (_, _, _) => fail('unexpected stream'),
      ),
    );
    await send(t, '正常请求');
    await t.pumpAndSettle();
    expect(prompts.single, '正常请求');
    expect(find.text('非流式'), findsOneWidget);
  });
}
