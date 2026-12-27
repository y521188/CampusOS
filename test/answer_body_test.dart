import 'package:campusos/presentation/answer_body.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:val_highlight_flutter/val_highlight_flutter.dart' show CodeView;
import 'package:val_latex_flutter/val_latex_flutter.dart' show Math;

import 'chat_threads_test.dart' show open, button;

void main() {
  Future<void> show(
    WidgetTester tester,
    String source, {
    double scale = 1,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: SizedBox(
              width: 294,
              child: SingleChildScrollView(child: AnswerBody(source)),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 70));
  }

  testWidgets('only finished model content gets rich layout', (t) async {
    const raw =
        r'## 预算'
        '\n\n'
        r'总价 $x+y$';
    final seen = <String>[];
    await open(
      t,
      ModelSession(['deepseek'], (_, q) async {
        seen.add(q);
        return () async => (answer: raw, error: null);
      }),
    );
    await t.enterText(find.byType(TextField), '**原问题**');
    await button(t, '核对发送');
    expect(seen.single, '**原问题**');
    expect(find.text('**原问题**'), findsOneWidget);
    expect(find.text('预算'), findsOneWidget);
    expect(find.byType(Math), findsOneWidget);
    expect(t.widget<AnswerBody>(find.byType(AnswerBody)).source, raw);
    await button(t, '新对话');
    expect(find.byType(AnswerBody), findsNothing);
  });

  testWidgets('bound complex and nested model output to literal text', (
    t,
  ) async {
    for (final text in [
      '> ' * 40 + 'text',
      'a **b** ' * 1000,
      r'$\def\f{\f}\f$',
    ]) {
      await show(t, text);
      expect(find.text(text), findsOneWidget);
      expect(find.byType(Math), findsNothing);
    }
  });

  testWidgets('heading, list, quote and emphasis are selectable', (t) async {
    await show(t, '## 解题\n\n1. **平方**\n2. 求和\n\n> 先化简。');
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(t.widget<Text>(find.text('解题')).style!.fontSize, 20);
    expect(find.text('平方'), findsOneWidget);
    expect(find.text('先化简。'), findsOneWidget);
    expect(find.text('2.  '), findsOneWidget);
  });

  testWidgets('inline and display math are isolated from code and currency', (
    t,
  ) async {
    await show(t, r'''用 $x^2$ 与 \(\sqrt{x}\)，价格 $5 和 $10。

$$\frac{1}{2}$$

\[
\int_0^1 x\,dx
\]

`$code$`''');
    final formulas = t.widgetList<Math>(find.byType(Math)).toList();
    expect(formulas.map((f) => f.tex), [
      'x^2',
      r'\sqrt{x}',
      r'\frac{1}{2}',
      r'\int_0^1 x\,dx',
    ]);
    expect(formulas.map((f) => f.displayMode), [false, false, true, true]);
    expect(find.text(r'$code$'), findsOneWidget);
  });

  testWidgets('narrow screen scrolls wide tables with math', (t) async {
    await show(t, r'''| 变量 | 公式 | 长列名是为了检查窄屏下表格的横向滚动 |
| --- | ---: | :---: |
| 一个值 | $x^2$ | 实例 |''', scale: 1.5);
    final table = find.byType(Table);
    expect(t.getSize(table).width, greaterThan(294));
    final initial = t.getTopLeft(table);
    await t.dragFrom(const Offset(230, 51), const Offset(-130, 0));
    await t.pumpAndSettle();
    expect(t.getTopLeft(table).dx, lessThan(initial.dx));
    expect(find.byType(Math), findsOneWidget);
  });

  testWidgets('copy preserves indentation and unescaped model code', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    const code = 'if (a < b && b > 2) {\n  print("x");\n}';
    await show(t, '```dart\n$code\n```');
    expect(
      t.widget<CodeView>(find.byType(CodeView)).language!.name.toLowerCase(),
      'dart',
    );
    expect(copied, isNull);
    await t.tap(find.byTooltip('复制代码'));
    await t.pump();
    expect(copied, code);
    expect(find.text('代码已复制'), findsOneWidget);
    await t.pumpAndSettle();
  });

  testWidgets(
    'stream catches up, unfinished fences stay literal, no delayed cross-talk',
    (t) async {
      const question = r'先算 $x';
      await show(t, question);
      expect(find.byType(Math), findsNothing);
      await show(t, question + r'$，再看代码。' + '\n\n```py\n' + r'print("$x$")');
      expect(find.byType(Math), findsOneWidget);
      expect(t.widget<CodeView>(find.byType(CodeView)).code, r'print("$x$")');
      await show(t, '新回答');
      expect(find.byType(Math), findsNothing);
      expect(find.text('新回答'), findsOneWidget);
    },
  );

  testWidgets('wide inline math can scroll, long content keeps original text', (
    t,
  ) async {
    final formula = 'a+' * 65;
    await show(t, '计算 \\(${formula}b\\)', scale: 1.4);
    final scrolls = t.widgetList<SingleChildScrollView>(
      find.byType(SingleChildScrollView),
    );
    expect(scrolls.any((s) => s.scrollDirection == Axis.horizontal), isTrue);
    final longAnswer = '**题目**' * 12000;
    await show(t, longAnswer);
    expect(find.text(longAnswer), findsOneWidget);
  });

  testWidgets('pending stream updates cannot repaint a replacement', (t) async {
    Widget body(String text) =>
        MaterialApp(home: Scaffold(body: AnswerBody(text)));
    await t.pumpWidget(body('旧'));
    await t.pumpWidget(body('旧内容'));
    await t.pumpWidget(body('新回答'));
    await t.pump(const Duration(milliseconds: 80));
    expect(find.text('新回答'), findsOneWidget);
    expect(find.textContaining('旧'), findsNothing);
    await t.pumpWidget(body('新回答继续'));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(milliseconds: 80));
    expect(t.takeException(), isNull);
  });

  testWidgets('inert links, no network images, invalid formulas show text', (
    t,
  ) async {
    await show(
      t,
      r'![图](https://example.org/a) [示例](https://example.org)'
      '\n\n'
      r'$$\unknowncommand{x}$$',
    );
    expect(find.byType(Image), findsNothing);
    expect(find.textContaining('https://example.org'), findsOneWidget);
    expect(find.text(r'\unknowncommand{x}'), findsOneWidget);
  });
}
