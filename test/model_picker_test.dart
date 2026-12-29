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
    await tap(t, '设为默认模型');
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
    expect(find.text('上次选择 · OpenRouter'), findsOneWidget);
    expect(find.text('a/m1'), findsNWidgets(2));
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
    await tap(t, '设为默认模型');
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
    await tap(t, '设为默认模型');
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

  testWidgets(
    'narrow sheet filters by both names and IDs without making requests',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 568);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      session = ModelSession([
        'deepseek',
        'qwen',
        'openRouter',
      ], (_, _) => fail('send'));
      handler = (_) async => <String, String>{};
      await open(t);
      await t.enterText(find.byType(TextField), 'draft');
      await tap(t, 'DeepSeek');
      expect(find.text('可获取模型'), findsOneWidget);
      expect(find.text('手动填写模型 ID'), findsOneWidget);
      final search = find.widgetWithText(TextField, '搜索服务商');
      await t.enterText(search, 'missing');
      await t.pumpAndSettle();
      expect(find.text('没有匹配的服务商'), findsOneWidget);
      await t.enterText(search, '千问');
      await t.pumpAndSettle();
      expect(find.text('通义千问'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('搜索服务商'), findsNothing);
      expect(find.text('draft'), findsOneWidget);
      await tap(t, 'DeepSeek');
      await t.enterText(search, 'QweN');
      t.view.viewInsets = const FakeViewPadding(bottom: 260);
      addTearDown(t.view.resetViewInsets);
      await t.pumpAndSettle();
      await tap(t, '通义千问');
      expect(find.text('获取模型'), findsNothing);
      expect(find.text('draft'), findsNothing);
      expect(session.selected, isNull);
      expect(calls.map((c) => c.method), ['load']);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'wide navigation and manual fallback keep the live choice isolated',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(960, 680);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      const original = (provider: 'deepseek', model: 'live', account: null);
      session.selected = original;
      handler = (call) async {
        if (call.method == 'load') {
          return {'provider': 'openai', 'model': 'stored'};
        }
        expect(call.method, 'list');
        return [
          {'id': 'a', 'name': 'Alpha'},
          {'id': 'draft', 'name': 'Beta'},
        ];
      };
      await open(t);
      expect(find.text('默认模型 · DeepSeek'), findsOneWidget);
      expect(find.text('stored'), findsNothing);
      expect(find.text('搜索服务商'), findsOneWidget);
      await tap(t, 'OpenRouter');
      expect(find.textContaining('公开目录'), findsOneWidget);
      await t.enterText(find.byType(TextField).last, 'draft');
      await tap(t, '获取模型');
      expect(
        t.getTopLeft(find.text('Beta')).dy,
        lessThan(t.getTopLeft(find.text('Alpha')).dy),
      );
      await t.enterText(find.byType(TextField), 'other');
      await t.pumpAndSettle();
      await tap(t, '手动填写模型 ID');
      expect(find.text('draft'), findsOneWidget);
      expect(t.testTextInput.isVisible, isTrue);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(session.selected, original);
      expect(calls.map((c) => c.method), ['load', 'list']);
    },
  );

  testWidgets(
    'invalid input cannot be saved and a valid pick clears the error',
    (t) async {
      handler = (call) async {
        if (call.method == 'load') return <String, String>{};
        expect(call.method, 'list');
        return [
          {'id': 'ready', 'name': 'Available'},
        ];
      };
      await open(t);
      expect(find.text('请勿填写密钥'), findsOneWidget);
      for (final value in ['', 'SK-invalid-example']) {
        await t.enterText(find.byType(TextField), value);
        await tap(t, '设为默认模型');
        expect(session.selected, isNull);
        expect(find.text('请输入有效的模型 ID'), findsOneWidget);
      }
      expect(calls.map((c) => c.method), ['load']);
      await tap(t, '获取模型');
      await tap(t, 'Available');
      expect(find.text('请输入有效的模型 ID'), findsNothing);
      expect(find.text('ready'), findsOneWidget);
      expect(calls.map((c) => c.method), ['load', 'list']);
    },
  );

  testWidgets('landscape keyboard keeps search and manual action available', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(568, 320);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    handler = (call) async {
      if (call.method == 'load') return <String, String>{};
      return [
        {'id': 'first', 'name': 'First'},
      ];
    };
    await open(t);
    await tap(t, '获取模型');
    await t.enterText(find.byType(TextField), 'other');
    t.view.viewInsets = const FakeViewPadding(bottom: 160);
    addTearDown(t.view.resetViewInsets);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byType(TextField).hitTestable(), findsOneWidget);
    await t.tap(find.byTooltip('手动填写模型 ID'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(t.testTextInput.isVisible, isTrue);
    expect(session.selected, isNull);
  });

  testWidgets('switch clears editor, account never saved or filled', (t) async {
    handler = (call) async => {'provider': 'openai', 'model': 'old'};
    await open(t);
    await tap(t, 'OpenAI');
    await tap(t, 'Cloudflare');
    expect(find.text('old'), findsOneWidget); // The saved summary remains.
    expect(
      t.widget<TextField>(find.byType(TextField).first).controller!.text,
      isEmpty,
    );
    expect(find.text('获取模型'), findsNothing);
    await t.enterText(find.byType(TextField).first, '@abc/chat');
    await t.enterText(find.byType(TextField).last, 'a' * 32);
    await tap(t, '设为默认模型');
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
