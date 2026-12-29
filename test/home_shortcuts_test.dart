import 'package:campusos/bootstrap.dart';
import 'package:campusos/presentation/home.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'home shortcuts are usable on a small screen and keep the draft',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 660);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        ModelScope(
          session: ModelSession(
            modelProviders(),
            (_, _) => fail('unexpected request'),
          ),
          child: CampusApp(workspace: mobileWorkspace()),
        ),
      );
      await tester.enterText(find.byType(TextField), '学习计划');
      await tester.pump();
      await tester.tap(find.text('作业中心'));
      await tester.pumpAndSettle();
      expect(find.text('读取作业'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('学习计划'), findsOneWidget);
      await tester.tap(find.byTooltip('打开侧栏'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(520, 304);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('设置').hitTestable(), findsOneWidget);
    },
  );
}
