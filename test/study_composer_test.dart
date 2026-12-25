import 'dart:async';

import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show open, button;
import 'widget_test.dart' show tap;

void main() {
  const approval = MethodChannel('org.campusos/consent');
  const sender = MethodChannel('org.campusos/approved_model');
  const docs = MethodChannel('org.campusos/documents');
  const web = MethodChannel('org.campusos/public-web');
  final bus =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  tearDown(() {
    for (final c in [approval, sender, docs, web]) {
      bus.setMockMethodCallHandler(c, null);
    }
  });
  Future<void> start(WidgetTester t) async {
    await open(
      t,
      ModelSession([
        'deepseek',
      ], (_, _) async => throw StateError('unexpected plain request')),
    );
    await t.enterText(find.byType(TextField), '计算一下');
    await button(t, '添加资料或工具');
  }

  testWidgets('explicit tool call and independent result receipt', (t) async {
    final steps = <String>[];
    bus.setMockMethodCallHandler(approval, (call) async {
      expect(call.method, 'confirmStudy');
      final mode = call.arguments['mode'];
      steps.add('核对$mode');
      if (mode == 'result') expect(call.arguments['result'], contains('= 64'));
      return 'receipt-$mode';
    });
    bus.setMockMethodCallHandler(sender, (call) async {
      final mode = call.arguments['mode'];
      steps.add('发送$mode');
      expect(call.arguments['key'], 'receipt-$mode');
      if (mode == 'plan') {
        return {'name': 'calculate', 'value': '(6+2)^2', 'id': 'req'};
      }
      return {'answer': '等于六十四'};
    });
    await start(t);
    await tap(t, '让 AI 选工具');
    await t.tap(find.byTooltip('核对发送'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 450));
    expect(steps, ['核对plan', '发送plan']);
    await tap(t, '取消');
    expect(find.text('计算一下'), findsOneWidget);
    expect(steps, hasLength(2));
    expect(find.textContaining('本轮工具'), findsNothing);
    await button(t, '添加资料或工具');
    await tap(t, '让 AI 选工具');
    steps.clear();
    await t.tap(find.byTooltip('核对发送'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 450));
    await tap(t, '计算');
    expect(steps, ['核对plan', '发送plan', '核对result', '发送result']);
    expect(find.text('等于六十四'), findsOneWidget);
    expect(find.textContaining('本轮工具'), findsNothing);
  });
  testWidgets('failed request resets tools', (t) async {
    bus.setMockMethodCallHandler(
      approval,
      (_) async => throw PlatformException(code: 'failed'),
    );
    await start(t);
    await tap(t, '让 AI 选工具');
    await button(t, '核对发送');
    expect(find.textContaining('本轮工具'), findsNothing);
    expect(find.text('计算一下'), findsOneWidget);
  });
  testWidgets('leaving consent discards the receipt without sending', (
    t,
  ) async {
    final pending = Completer<String?>();
    var calls = 0;
    bus.setMockMethodCallHandler(approval, (_) => pending.future);
    bus.setMockMethodCallHandler(sender, (_) async {
      calls++;
      return {'answer': '无效'};
    });
    await start(t);
    await tap(t, '让 AI 选工具');
    await t.tap(find.byTooltip('核对发送'));
    await t.pump();
    await t.pageBack();
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    pending.complete('old-receipt');
    await t.pumpAndSettle();
    expect(calls, 0);
  });
  for (final background in [false, true]) {
    for (final phase in ['consent', 'plan', 'confirm', 'result']) {
      testWidgets(
        'leaving during $phase cancels tools, background=$background',
        (t) async {
          final pending = Completer<void>();
          final calls = <String>[];
          bus.setMockMethodCallHandler(approval, (call) async {
            if (phase == 'consent') await pending.future;
            return 'receipt';
          });
          bus.setMockMethodCallHandler(sender, (call) async {
            final mode = call.arguments['mode'] as String;
            calls.add(mode);
            if (mode == phase) await pending.future;
            if (mode == 'plan') {
              return {'name': 'calculate', 'value': '6+2', 'id': 'req'};
            }
            return {'answer': '过期回复'};
          });
          await start(t);
          await tap(t, '让 AI 选工具');
          await t.tap(find.byTooltip('核对发送'));
          await t.pump();
          if (phase == 'confirm' || phase == 'result') {
            await t.pump(const Duration(milliseconds: 450));
          }
          if (phase == 'result') {
            await t.tap(find.text('计算'));
            await t.pump();
            await t.pump(const Duration(milliseconds: 450));
          }
          final expected = [
            if (phase != 'consent') 'plan',
            if (phase == 'result') 'result',
          ];
          expect(calls, expected);
          if (background) {
            for (final stage in [
              AppLifecycleState.inactive,
              AppLifecycleState.hidden,
              AppLifecycleState.paused,
              AppLifecycleState.hidden,
              AppLifecycleState.inactive,
              AppLifecycleState.resumed,
            ]) {
              t.binding.handleAppLifecycleStateChanged(stage);
              await t.pump();
            }
          } else {
            final nav = t.state<NavigatorState>(find.byType(Navigator).first);
            nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
            await t.pump();
            await t.pump(const Duration(seconds: 1));
            nav.pop();
            await t.pump();
            await t.pump(const Duration(seconds: 1));
          }
          await t.pump();
          if (phase == 'confirm') await t.tap(find.text('计算'));
          pending.complete();
          await t.pumpAndSettle();
          expect(calls, expected);
          expect(find.text('计算表达式'), findsNothing);
          expect(find.text('过期回复'), findsNothing);
          expect(find.textContaining('本轮工具'), findsNothing);
          expect(find.textContaining('工具流程已停止'), findsOneWidget);
          expect(find.text('计算一下'), findsOneWidget);
        },
      );
    }
  }

  testWidgets('document adds a reviewed excerpt to the draft only', (t) async {
    bus.setMockMethodCallHandler(
      docs,
      (call) async => call.method == 'open'
          ? {'count': 1, 'text': '教材原文', 'kind': 'TXT', 'ocr': false}
          : null,
    );
    await start(t);
    await tap(t, '读取文档');
    await t.enterText(find.byType(TextField), '只取这段');
    await t.tap(find.textContaining('使用摘录'));
    await t.pumpAndSettle();
    final draft = t.widget<TextField>(find.byType(TextField)).controller!.text;
    expect(draft, contains('计算一下'));
    expect(draft, contains('只取这段'));
    expect(draft, isNot(contains('教材原文')));
  });
  testWidgets('web search entry makes no background request', (t) async {
    var count = 0;
    bus.setMockMethodCallHandler(web, (call) async {
      count++;
      return [];
    });
    await start(t);
    await tap(t, '联网搜索与网页阅读');
    expect(find.text('联网资料'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('计算一下'), findsOneWidget);
    expect(count, 0);
  });
}
