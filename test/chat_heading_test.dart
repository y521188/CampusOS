import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show first, open;
import 'widget_test.dart' show tap;

void main() {
  testWidgets(
    'model heading opens the local picker and cancel keeps the draft',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 660);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final session = ModelSession([
        'deepseek',
      ], (_, _) => fail('unexpected request'));
      await open(t, session);
      expect(find.text('从一个问题开始'), findsOneWidget);
      await t.enterText(find.byType(TextField), '项目范围');
      await tap(t, 'DeepSeek · one');
      expect(find.text('仅在本次对话使用'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('项目范围'), findsOneWidget);
      expect(session.selected, first);
    },
  );
}
