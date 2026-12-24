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
      final session = ModelSession(['deepseek', 'cloudflare'], (
        choice,
        q,
      ) async {
        expect(choice.model, 'demo-chat');
        inputs.add(q);
        if (inputs.length == 1) return (answer: null, error: 'denied');
        return (answer: '示例回答', error: null);
      });
      await t.pumpWidget(
        ModelScope(
          session: session,
          child: CampusApp(workspace: mobileWorkspace()),
        ),
      );
      await menu(t, '设置');
      await tap(t, '模型服务');
      await t.enterText(find.byType(TextField), 'demo-chat');
      await tap(t, '使用此模型');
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
      expect(inputs, ['示例问题', '示例问题', '第二次']);
      await t.pageBack();
      await t.pumpAndSettle();
      await tap(t, '模型对话');
      expect(find.text('示例回答'), findsNothing);
    },
  );
}
