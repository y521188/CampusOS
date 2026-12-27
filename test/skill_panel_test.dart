import 'package:campusos/presentation/skill_panel.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/presentation/home.dart';
import 'package:campusos/bootstrap.dart';

import 'chat_threads_test.dart' show button;
import 'widget_test.dart' show tap;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'native_tool_card_test.dart' show press;

void main() {
  testWidgets(
    'picker binds to this draft without saving or sending the result',
    (t) async {
      var grants = 0;
      final session =
          ModelSession(['deepseek'], (_, text) async {
              grants++;
              expect(text, contains('本次参数样本'));
              return () async => (answer: 'DONE\n预算完成', error: null);
            })
            ..selected = (
              provider: 'deepseek',
              model: 'deepseek-flash',
              account: null,
            );
      await t.pumpWidget(
        ModelScope(
          session: session,
          child: CampusApp(workspace: mobileWorkspace()),
        ),
      );
      await tap(t, '模型对话');
      await t.enterText(find.byType(TextField), '旧草稿');
      await button(t, '添加资料或工具');
      await press(t, '工具与技能');
      await press(t, '载入预算示例');
      await press(t, '预览技能');
      await t.enterText(find.byType(TextField), '本次参数样本');
      await t.pump();
      await press(t, '核对并运行');
      await press(t, '把结果加入草稿');
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        '旧草稿\n\n预算完成\n',
      );
      expect(grants, 1);
    },
  );
  testWidgets('preview is local and a task uses only selected tools', (
    t,
  ) async {
    t.view.physicalSize = const Size(360, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final calls = <String>[];
    await t.pumpWidget(
      MaterialApp(
        home: SkillPanel(
          current: () => true,
          prepare: (text) async {
            calls.add(text);
            return () async =>
                calls.length == 1 ? 'USE calculate\n20-5' : 'DONE\n剩余 15 元';
          },
        ),
      ),
    );
    await press(t, '载入预算示例');
    await press(t, '预览技能');
    expect(calls, isEmpty);
    await t.enterText(find.byType(TextField), '预算20元，已付5元');
    await press(t, '计算');
    await press(t, '核对并运行');
    expect(calls.single, contains('预算20元'));
    expect(calls.single, isNot(contains('"ask"')));
    expect(find.text('20-5'), findsOneWidget);
    await press(t, '计算表达式');
    expect(calls, hasLength(1));
    await press(t, '核对并继续');
    expect(calls.last, contains('20-5 = 15'));
    expect(find.text('剩余 15 元'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('invalid import and retired conversations do not dispatch', (
    t,
  ) async {
    var current = true;
    await t.pumpWidget(
      MaterialApp(
        home: SkillPanel(
          current: () => current,
          prepare: (_) async => fail('dispatch'),
        ),
      ),
    );
    await t.enterText(find.byType(TextField), '---\nname: abc\n---\nxyz');
    await press(t, '预览技能');
    expect(find.textContaining('检查技能'), findsOneWidget);
    await press(t, '载入预算示例');
    await press(t, '预览技能');
    await t.enterText(find.byType(TextField), '12+3');
    await t.pump();
    current = false;
    await press(t, '核对并运行');
    expect(t.takeException(), isNull);
  });
}
