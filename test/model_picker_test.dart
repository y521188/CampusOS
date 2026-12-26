import 'dart:async';

import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/presentation/model_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bus = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late ModelSession session;
  late List<MethodCall> calls;
  late Future<Object?> Function(MethodCall) handler;

  setUp(() {
    calls = [];
    session = ModelSession([
      'deepseek',
      'openRouter',
      'cloudflare',
      'openai',
    ], (_, _) => throw StateError('unexpected chat request'));
    bus.setMockMethodCallHandler(modelDirectory, (call) {
      calls.add(call);
      return handler(call);
    });
  });
  tearDown(() => bus.setMockMethodCallHandler(modelDirectory, null));

  Future<void> open(WidgetTester t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push<void>(
                c,
                MaterialPageRoute(builder: (_) => ModelSettings(session)),
              ),
              child: const Text('设置'),
            ),
          ),
        ),
      ),
    );
    await tap(t, '设置');
  }

  testWidgets('older host without ModelDirectory allows manual use only', (
    t,
  ) async {
    handler = (call) async => throw MissingPluginException();
    await open(t);
    expect(find.text('获取模型'), findsNothing);
    expect(find.textContaining('仅本次有效'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'manual-chat');
    await tap(t, '使用此模型');
    expect(session.selected?.model, 'manual-chat');
    expect(calls.map((c) => c.method), ['load']);
  });

  testWidgets('local search by name or ID, refresh, pick, remember and clear', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(340, 614);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    var stored = {'provider': 'openRouter', 'model': 'a/m1'};
    handler = (call) async {
      switch (call.method) {
        case 'load':
          return stored;
        case 'save':
          stored = Map<String, String>.from(call.arguments);
          return stored;
        case 'clear':
          stored = {};
          return stored;
        case 'list':
          expect(call.arguments, 'openRouter');
          return [
            {'id': 'a/m1', 'name': 'Alpha'},
            {'id': 'b/test:free', 'name': 'Beta'},
          ];
        default:
          fail(call.method);
      }
    };
    await open(t);
    expect(find.text('a/m1'), findsOneWidget);
    await tap(t, '获取模型');
    expect(find.text('Alpha'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'BET');
    await t.pump();
    expect(find.text('Alpha'), findsNothing);
    await t.enterText(find.byType(TextField), 'b/TEST');
    await t.pump();
    expect(find.text('Beta'), findsOneWidget);
    expect(calls.map((c) => c.method), ['load', 'list']);
    await t.tap(find.byTooltip('刷新模型'));
    await t.pumpAndSettle();
    await tap(t, 'Beta');
    expect(find.text('b/test:free'), findsOneWidget);
    expect(session.selected, isNull);
    expect(stored['model'], 'a/m1');
    await tap(t, '使用此模型');
    expect(stored, {'provider': 'openRouter', 'model': 'b/test:free'});
    expect(session.selected?.model, 'b/test:free');
    await tap(t, '设置');
    await tap(t, '清除上次选择');
    expect(session.selected, isNull);
    expect(stored, isEmpty);
    expect(find.text('b/test:free'), findsNothing);
    expect(find.text('清除上次选择'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('rejection, empty list, cancellation and manual fallback', (
    t,
  ) async {
    var attempt = 0;
    handler = (call) async {
      if (call.method == 'list') {
        expect(call.arguments, 'deepseek');
        if (++attempt == 1) {
          throw PlatformException(code: 'denied', message: 'private');
        }
        if (attempt == 2) return [];
        return null;
      }
      return {};
    };
    await open(t);
    await t.enterText(find.byType(TextField), 'manual');
    await tap(t, '获取模型');
    expect(find.textContaining('访问权限'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    await tap(t, '重新获取');
    expect(find.textContaining('未返回'), findsOneWidget);
    await tap(t, '重新获取');
    expect(find.text('已取消获取'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('manual'), findsOneWidget);
    await tap(t, '使用此模型');
    expect(session.selected?.model, 'manual');
  });

  testWidgets('popping pending request cancels and discards late reply', (
    t,
  ) async {
    final pending = Completer<Object?>();
    handler = (call) async {
      if (call.method == 'list') return await pending.future;
      return <String, String>{};
    };
    await open(t);
    await t.tap(find.text('获取模型'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('正在获取模型…'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(calls.last.method, 'cancel');
    pending.complete([
      {'id': 'late', 'name': 'Late'},
    ]);
    await t.pumpAndSettle();
    expect(find.text('late'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('switch clears editor, account never saved or filled', (t) async {
    handler = (call) async => {'provider': 'openai', 'model': 'old'};
    await open(t);
    await tap(t, 'OpenAI');
    await tap(t, 'Cloudflare');
    expect(find.text('old'), findsNothing);
    expect(find.text('获取模型'), findsNothing);
    await t.enterText(find.byType(TextField).first, '@abc/chat');
    await t.enterText(find.byType(TextField).last, 'a' * 32);
    await tap(t, '使用此模型');
    expect(calls.last.arguments, {
      'provider': 'cloudflare',
      'model': '@abc/chat',
    });
    expect(session.selected?.account, 'a' * 32);
  });
}

Future<void> tap(WidgetTester t, String label) async {
  final target = find.text(label).last;
  await t.ensureVisible(target);
  await t.tap(target);
  await t.pumpAndSettle();
}
