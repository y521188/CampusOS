import 'dart:async';

import 'package:campusos/main.dart' show configuredCampusApp;
import 'package:campusos/presentation/design.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show button, first, open, second;
import 'widget_test.dart' show tap;

void main() {
  final field = find.byType(TextField);
  testWidgets(
    'app sends an explicit level for confirmation, retaining the draft on cancel',
    (t) async {
      final bus = t.binding.defaultBinaryMessenger;
      const consent = MethodChannel('org.campusos/consent');
      final requests = <Map>[];
      bus.setMockMethodCallHandler(consent, (call) async {
        expect(call.method, 'confirmText');
        requests.add(call.arguments as Map);
        return null;
      });
      addTearDown(() => bus.setMockMethodCallHandler(consent, null));
      final app = configuredCampusApp(
        ValueNotifier(ThemeMode.light),
        ValueNotifier(CampusStyle.simple),
      );
      (app as ModelScope).session.selected = (
        provider: 'deepseek',
        model: 'deepseek-flash',
        account: null,
      );
      await t.pumpWidget(app);
      await tap(t, '模型对话');
      await t.enterText(field, '比较报价');
      await button(t, '添加资料或工具');
      await tap(t, '推理强度');
      expect(find.text('最高'), findsOneWidget);
      expect(find.text('中'), findsNothing);
      await tap(t, '高');
      await button(t, '核对发送');
      expect(requests.single['effort'], 'high');
      expect(requests.single['stream'], true);
      expect(requests.single['question'], '比较报价');
      expect(find.text('比较报价'), findsOneWidget);
    },
  );
  final calls = <String>[];
  const levels = ['none', 'low', 'high', 'max'];
  late ModelSession session;
  setUp(() {
    calls.clear();
    session = ModelSession(
      ['deepseek'],
      (_, text) async {
        calls.add('default/$text');
        return () async => (answer: '已答', error: null);
      },
      requestWithEffort: (_, text, level) async {
        calls.add('$level/$text');
        return () async => (answer: '已答', error: null);
      },
      reasoningLevels: (_, model) => model == 'one' ? levels : [],
    );
  });

  Future<void> pick(WidgetTester t, String label) async {
    await button(t, '添加资料或工具');
    await tap(t, '推理强度');
    expect(find.text('超高'), findsNothing);
    await tap(t, label);
  }

  testWidgets('levels are scoped to a conversation and only sent explicitly', (
    t,
  ) async {
    await open(t, session);
    await t.enterText(field, '比较报价');
    await pick(t, '高');
    await pick(t, '取消');
    expect(calls, isEmpty);
    await button(t, '核对发送');
    await button(t, '新对话');
    await t.enterText(field, '另一段对话');
    await button(t, '核对发送');
    await button(t, '历史对话');
    await tap(t, '比较报价');
    await button(t, '添加资料或工具');
    expect(find.text('高'), findsOneWidget);
    await tap(t, '推理强度');
    await tap(t, '关闭');
    await t.enterText(field, '关闭推理');
    await button(t, '核对发送');
    await pick(t, '默认');
    await t.enterText(field, '恢复默认');
    await button(t, '核对发送');
    expect(calls, ['high/比较报价', 'default/另一段对话', 'none/关闭推理', 'default/恢复默认']);
  });

  testWidgets(
    'single tool mode revokes normal grants and omits effort on both requests',
    (t) async {
      const consent = MethodChannel('org.campusos/consent');
      const sender = MethodChannel('org.campusos/approved_model');
      final mock = t.binding.defaultBinaryMessenger.setMockMethodCallHandler;
      final requests = <MethodCall>[];
      mock(consent, (call) async {
        requests.add(call);
        return 'one-use-${call.arguments['mode']}';
      });
      mock(sender, (call) async {
        requests.add(call);
        return call.arguments['mode'] == 'plan'
            ? {'name': 'calculate', 'value': '6*7', 'id': 'c1'}
            : {'answer': '四十二'};
      });
      addTearDown(() {
        mock(consent, null);
        mock(sender, null);
      });
      await open(t, session);
      await pick(t, '高');
      await t.enterText(field, '算一算');
      final prior = await session.prepareConversation(first, 'old');
      await button(t, '添加资料或工具');
      await tap(t, '让 AI 选工具');
      expect(await session.prepareConversation(first, 'wrong mode'), isNull);
      await t.tap(find.byTooltip('核对发送'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await tap(t, '计算');
      expect(find.text('四十二'), findsOneWidget);
      expect(requests.map((c) => c.method), [
        'confirmStudy',
        'ask',
        'confirmStudy',
        'ask',
      ]);
      expect(requests.map((c) => c.arguments['mode']), [
        'plan',
        'plan',
        'result',
        'result',
      ]);
      for (final call in requests) {
        expect((call.arguments as Map).containsKey('effort'), isFalse);
      }
      expect((await prior!()).error, 'denied');
      expect(calls, ['high/old']);
      await button(t, '添加资料或工具');
      expect(find.text('高'), findsOneWidget);
    },
  );

  testWidgets(
    'unsupported model and one-off tools never show a false active level',
    (t) async {
      await open(t, session);
      await pick(t, '最高');
      await button(t, '添加资料或工具');
      await tap(t, '让 AI 选工具');
      await button(t, '添加资料或工具');
      expect(find.text('本轮工具不使用推理设置'), findsOneWidget);
      expect(find.text('最高'), findsNothing);
      await tap(t, '推理强度');
      expect(find.byType(AlertDialog), findsNothing);
      await tap(t, '让 AI 选工具');
      await t.pageBack();
      await t.pumpAndSettle();
      session.selected = second;
      await tap(t, '模型对话');
      await button(t, '添加资料或工具');
      expect(find.text('推理强度'), findsNothing);
    },
  );

  testWidgets('changing away and back while waiting invalidates the approval', (
    t,
  ) async {
    final approval = Completer<ApprovedSend?>();
    final waiting = ModelSession(
      ['deepseek'],
      (_, _) => fail('unexpected default'),
      requestWithEffort: (_, _, _) => approval.future,
      reasoningLevels: (_, _) => levels,
    );
    await open(t, waiting);
    await pick(t, '高');
    await t.enterText(field, '草稿');
    await t.tap(find.byTooltip('核对发送'));
    await t.pump();
    final add = find.widgetWithIcon(IconButton, Icons.add_circle_outline);
    expect(t.widget<IconButton>(add).onPressed, isNull);
    waiting.selected = second;
    waiting.selected = first;
    approval.complete(() => fail('late dispatch'));
    await t.pumpAndSettle();
    expect(find.text('草稿'), findsOneWidget);
    expect(find.textContaining('未发送'), findsOneWidget);
  });

  testWidgets(
    'prepared conversation is single use and tied to the selected model',
    (t) async {
      await open(t, session);
      await pick(t, '低');
      final send = await session.prepareConversation(first, '下一步');
      expect((await send!()).answer, '已答');
      expect((await send()).error, 'denied');
      final revoked = await session.prepareConversation(first, '下一步');
      session.selected = second;
      expect((await revoked!()).error, 'denied');
      expect(await session.prepareConversation(first, '旧模型'), isNull);
      expect(calls, ['low/下一步', 'low/下一步']);
    },
  );

  testWidgets(
    'a round trip to another thread revokes both pending and ready grants',
    (t) async {
      late Completer<ApprovedSend?> pending;
      Future<ApprovedSend?> grant(String text) async {
        if (text == 'waiting') return pending.future;
        return () => fail('dispatched an outdated request');
      }

      final s = ModelSession(
        ['deepseek'],
        (_, text) => grant(text),
        requestWithEffort: (_, text, _) => grant(text),
        reasoningLevels: (_, _) => levels,
      );
      await open(t, s);
      await t.enterText(field, '原来的问题');
      for (final high in [false, true]) {
        pending = Completer<ApprovedSend?>();
        if (high) await pick(t, '高');
        final ready = await s.prepareConversation(first, 'ready');
        final waiting = s.prepareConversation(first, 'waiting');
        await button(t, '新对话');
        await button(t, '历史对话');
        await tap(t, '原来的问题');
        pending.complete(() => fail('late send'));
        expect(await waiting, isNull);
        expect((await ready!()).error, 'denied');
        expect(find.text('原来的问题'), findsOneWidget);
      }
    },
  );

  testWidgets('changing effort back never reactivates a prepared send', (
    t,
  ) async {
    await open(t, session);
    await pick(t, '低');
    final ready = await session.prepareConversation(first, '原始文本');
    await pick(t, '高');
    await pick(t, '低');
    expect((await ready!()).error, 'denied');
  });

  testWidgets('narrow screens can reach the last choice', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 568);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    await open(t, session);
    await button(t, '添加资料或工具');
    await tap(t, '推理强度');
    await t.ensureVisible(find.text('最高'));
    await tap(t, '最高');
    await button(t, '添加资料或工具');
    expect(find.text('最高'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
