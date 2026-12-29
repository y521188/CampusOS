import 'dart:async';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/presentation/home.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart' show tap;

void main() {
  final field = find.byType(TextField);
  final arrow = find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded);
  const choice = (provider: 'deepseek', model: 'example', account: null);

  Future<void> start(WidgetTester t, ModelSession session) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 740);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(
      ModelScope(
        session: session,
        child: CampusApp(workspace: mobileWorkspace()),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> type(WidgetTester t, String text) async {
    await t.tap(field);
    await t.pumpAndSettle();
    expect(t.testTextInput.isVisible, isTrue);
    final config = t.testTextInput.setClientArgs!;
    expect(config['enableSuggestions'], isTrue);
    expect(config['enableIMEPersonalizedLearning'], isFalse);
    expect(config['autocorrect'], isFalse);
    t.testTextInput.enterText(text);
    await t.pumpAndSettle();
    expect(find.text(text), findsOneWidget);
  }

  Future<void> transfer(WidgetTester t) async {
    await t.tap(arrow);
    await t.pumpAndSettle();
  }

  testWidgets('switching fields keeps the keyboard and both values', (t) async {
    await start(t, ModelSession(['cloudflare'], (_, _) => fail('unexpected')));
    await tap(t, '模型对话');
    await t.enterText(field.first, 'example');
    await t.tap(field.last);
    await t.pumpAndSettle();
    expect(t.testTextInput.isVisible, isTrue);
    t.testTextInput.enterText('123');
    await t.pump();
    await t.tap(find.text('模型服务'));
    await t.pumpAndSettle();
    expect(t.testTextInput.isVisible, isFalse);
    expect(find.text('example'), findsOneWidget);
    expect(find.text('123'), findsOneWidget);
  });

  testWidgets('tap outside or drag dismisses without consuming the gesture', (
    t,
  ) async {
    final session = ModelSession(['deepseek'], (_, _) => fail('unexpected'))
      ..selected = choice;
    await start(t, session);
    await type(t, '保留这份草稿');
    await t.tap(field);
    await t.pumpAndSettle();
    expect(t.testTextInput.isVisible, isTrue);
    await t.tap(find.text('CampusOS'));
    await t.pumpAndSettle();
    expect(t.testTextInput.isVisible, isFalse);
    expect(find.text('保留这份草稿'), findsOneWidget);
    await t.tap(field);
    await t.pumpAndSettle();
    await transfer(t);
    await type(t, '对话草稿');
    final drag = await t.startGesture(const Offset(180, 330));
    await drag.moveBy(const Offset(0, 2));
    await t.pump();
    expect(t.testTextInput.isVisible, isTrue);
    await drag.moveBy(const Offset(0, 48));
    await t.pump();
    expect(t.testTextInput.isVisible, isFalse);
    await drag.up();
    await t.tap(field);
    await t.pumpAndSettle();
    await t.tapAt(const Offset(180, 330));
    await t.pumpAndSettle();
    expect(t.testTextInput.isVisible, isFalse);
    expect(find.text('对话草稿'), findsOneWidget);
    await t.tap(field);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('历史对话'));
    await t.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
  });

  testWidgets('home tap opens keyboard and only transfers after setup', (
    t,
  ) async {
    final approvals = <String>[];
    await start(
      t,
      ModelSession(['deepseek'], (_, q) async {
        approvals.add(q);
        return null;
      }),
    );
    expect(t.widget<IconButton>(arrow).onPressed, isNull);
    await type(t, '请解释极限\n举个例子');
    t.view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(t.view.resetViewInsets);
    await t.pumpAndSettle();
    expect(t.getBottomLeft(field).dy, lessThanOrEqualTo(420));
    t.view.resetViewInsets();
    await t.pumpAndSettle();
    await transfer(t);
    expect(find.text('模型服务'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('请解释极限\n举个例子'), findsOneWidget);
    await transfer(t);
    await type(t, 'example');
    await tap(t, '设为默认模型');
    expect(find.text('请解释极限\n举个例子'), findsOneWidget);
    await type(t, '修改后的问题');
    expect(approvals, isEmpty);
    await t.tap(find.byTooltip('核对发送'));
    await t.pumpAndSettle();
    expect(approvals, ['修改后的问题']);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(t.widget<TextField>(field).controller!.text, isEmpty);
  });

  testWidgets('home, demo and existing model drafts stay separate', (t) async {
    final session = ModelSession(['deepseek'], (_, _) => fail('unexpected'))
      ..selected = choice;
    await start(t, session);
    await tap(t, '模型对话');
    await type(t, '原来的草稿');
    await t.pageBack();
    await t.pumpAndSettle();
    await type(t, '首页问题');
    await tap(t, '先看看');
    expect(find.text('首页问题'), findsNothing);
    await t.enterText(field, '演示问题');
    await tap(t, '退出演示');
    expect(find.text('首页问题'), findsOneWidget);
    await transfer(t);
    expect(find.text('首页问题'), findsOneWidget);
    await t.tap(find.byTooltip('历史对话'));
    await t.pumpAndSettle();
    await tap(t, '原来的草稿');
    expect(find.text('原来的草稿'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    await tap(t, '先看看');
    expect(find.text('演示问题'), findsOneWidget);
  });

  testWidgets('a pending reply keeps its thread and home keeps its draft', (
    t,
  ) async {
    final reply = Completer<ModelReply>();
    final session = ModelSession(
      ['deepseek'],
      (_, _) async =>
          () => reply.future,
    )..selected = choice;
    await start(t, session);
    await tap(t, '模型对话');
    await t.enterText(field, '上一个问题');
    await t.tap(find.byTooltip('核对发送'));
    await t.pump();
    await t.pageBack();
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    await type(t, '下一个问题');
    await transfer(t);
    expect(find.text('下一个问题'), findsOneWidget);
    expect(arrow, findsOneWidget);
    expect(find.textContaining('草稿已保留'), findsOneWidget);
    reply.complete((answer: '上一个回答', error: null));
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    await transfer(t);
    expect(find.text('下一个问题'), findsOneWidget);
    expect(find.text('上一个回答'), findsNothing);
    await t.tap(find.byTooltip('历史对话'));
    await t.pumpAndSettle();
    await tap(t, '上一个问题');
    expect(find.text('上一个回答'), findsOneWidget);
  });
}
