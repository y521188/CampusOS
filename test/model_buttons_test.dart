import 'package:campusos/bootstrap.dart';
import 'package:campusos/presentation/home.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart' show menu, tap;

void main() {
  testWidgets(
    'configure from settings, cancel, retry explicitly, send only this question',
    (t) async {
      final inputs = <String>[];
      final sent = <String>[];
      final session = ModelSession(['deepseek', 'cloudflare'], (
        choice,
        q,
      ) async {
        expect(choice.model, 'demo-chat');
        inputs.add(q);
        if (inputs.length == 1) return null;
        return () async {
          sent.add(q);
          return (answer: '示例回答', error: null);
        };
      });
      await t.pumpWidget(
        ModelScope(
          session: session,
          child: CampusApp(workspace: mobileWorkspace()),
        ),
      );
      expect(find.byType(TextField), findsOneWidget);
      await menu(t, '设置');
      await tap(t, '模型服务');
      await t.enterText(find.byType(TextField), 'demo-chat');
      await tap(t, '设为默认模型');
      await t.pageBack();
      await t.pumpAndSettle();
      await tap(t, '模型对话');
      for (final question in ['示例问题', '示例问题', '第二次']) {
        await t.enterText(find.byType(TextField), question);
        await t.tap(find.byTooltip('核对发送'));
        await t.pumpAndSettle();
        if (inputs.length == 1) {
          expect(find.textContaining('未发送'), findsOneWidget);
          expect(find.text(question), findsOneWidget);
        }
      }
      expect(sent, ['示例问题', '第二次']);
      expect(inputs, ['示例问题', '示例问题', '第二次']);
      await t.pageBack();
      await t.pumpAndSettle();
      await tap(t, '模型对话');
      expect(find.text('示例回答'), findsNWidgets(2));
    },
  );

  testWidgets('unregistered providers cannot open a conversation', (t) async {
    final session = ModelSession([
      'unregistered',
    ], (choice, q) => throw StateError('unexpected'));
    await t.pumpWidget(
      ModelScope(
        session: session,
        child: CampusApp(workspace: mobileWorkspace()),
      ),
    );
    expect(find.text('模型对话'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    await menu(t, '设置');
    expect(find.text('模型服务'), findsNothing);
  });

  testWidgets(
    'validate offscreen fields and handle a short keyboard viewport',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 660);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final session = ModelSession(['cloudflare'], (choice, q) async => null);
      await t.pumpWidget(
        ModelScope(
          session: session,
          child: CampusApp(workspace: mobileWorkspace()),
        ),
      );
      await tap(t, '模型对话');
      final fields = find.byType(TextField);
      await t.enterText(fields.last, 'a' * 32);
      await t.ensureVisible(find.text('设为默认模型'));
      await tap(t, '设为默认模型');
      expect(session.selected, isNull);
      await t.enterText(fields.first, 'example');
      await t.ensureVisible(find.text('设为默认模型'));
      await tap(t, '设为默认模型');
      expect(session.selected?.account, 'a' * 32);
      t.view.physicalSize = const Size(360, 220);
      await t.pumpAndSettle();
      await t.enterText(fields, '第一行\n第二行\n第三行');
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('核对发送'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.textContaining('未发送'), findsOneWidget);
    },
  );
}
