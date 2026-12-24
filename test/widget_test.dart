import 'package:campusos/bootstrap.dart';
import 'package:campusos/presentation/design.dart';
import 'package:campusos/presentation/home.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).first);
  await tester.pumpAndSettle();
}

Future<void> launch(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 760);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(CampusApp(workspace: mobileWorkspace()));
  await tester.pumpAndSettle();
}

Future<void> menu(WidgetTester tester, String name) async {
  await tester.tap(find.byTooltip('打开侧栏'));
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(of: find.byType(Drawer), matching: find.text(name)),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('style is independent of brightness and keeps a draft', (
    tester,
  ) async {
    await launch(tester);
    await tap(tester, '先看看');
    await tap(tester, '范围管理');
    await tester.enterText(find.byType(TextField), '提纲');
    await menu(tester, '设置');
    Set<CampusStyle> selected() => tester
        .widget<SegmentedButton<CampusStyle>>(
          find.byType(SegmentedButton<CampusStyle>),
        )
        .selected;
    expect(selected(), {CampusStyle.simple});
    await tap(tester, '轻玻璃');
    await tap(tester, '黑色');
    expect(selected(), {CampusStyle.glass});
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsOneWidget);
    expect(find.text('提纲'), findsOneWidget);
    await menu(tester, '设置');
    await tap(tester, '简约');
    expect(selected(), {CampusStyle.simple});
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
  });

  testWidgets('welcome and platform page do not invent accounts', (
    tester,
  ) async {
    await launch(tester);
    expect(find.text('范围管理'), findsNothing);
    await tap(tester, '连接平台');
    expect(find.text('未连接'), findsNWidgets(3));
    await tap(tester, '返回对话');
    await menu(tester, '课程表');
    expect(find.text('暂未连接课表'), findsOneWidget);
  });

  testWidgets('attach, send, open history, leave demo', (tester) async {
    await launch(tester);
    await tap(tester, '先看看');
    await tap(tester, '范围管理');
    expect(find.byType(InputChip), findsOneWidget);
    expect(find.byType(SelectableText), findsNothing);
    await tester.enterText(find.byType(TextField), '怎么写');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsNWidgets(2));
    await menu(tester, '新对话');
    expect(find.byType(SelectableText), findsNothing);
    await menu(tester, '范围管理');
    expect(find.byType(SelectableText), findsNWidgets(2));
    await tester.drag(find.byType(ListView).first, const Offset(0, 350));
    await tester.pumpAndSettle();
    await tap(tester, '退出演示');
    expect(find.text('先看看'), findsOneWidget);
  });

  testWidgets('filter, bring to chat, week, theme', (tester) async {
    await launch(tester);
    await tap(tester, '先看看');
    await tap(tester, '查看全部');
    await tap(tester, '学习通');
    expect(find.text('阅读练习'), findsNothing);
    await tap(tester, '实验报告');
    await tap(tester, '带到对话');
    expect(find.byType(InputChip), findsOneWidget);
    await menu(tester, '课程表');
    expect(find.text('课程表 · 演示'), findsOneWidget);
    expect(find.textContaining('周日'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await menu(tester, '设置');
    await tap(tester, '黑色');
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
  });
}
