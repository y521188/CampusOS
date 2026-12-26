import 'package:campusos/bootstrap.dart';
import 'package:campusos/presentation/home.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/presentation/task_tools.dart';
import 'package:campusos/services/agent_run.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show button, second;
import 'widget_test.dart' show tap;

const _choice = (provider: 'deepseek', model: 'deepseek-flash', account: null);
const _goal = '计算差值';
const _edit = '选择本次任务可用工具';

Future<void> _press(WidgetTester t, String label) async {
  final target = find.text(label).last;
  await Scrollable.ensureVisible(t.element(target), alignment: .5);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> _continuous(WidgetTester t) async {
  await button(t, '添加资料或工具');
  await _press(t, '连续任务');
}

void main() {
  late ModelSession session;
  final prompts = <String>[];
  final plans = <AgentPlan>[];
  final answers = <String>[];
  final decisions = <AgentDecision>[];
  var denyNext = false;

  Future<void> setup(WidgetTester t, {bool native = false}) async {
    prompts.clear();
    plans.clear();
    answers.clear();
    decisions.clear();
    denyNext = false;
    session = ModelSession(
      ['deepseek'],
      (_, text) async {
        prompts.add(text);
        return () async => (answer: answers.removeAt(0), error: null);
      },
      requestWithEffort: (_, _, _) => fail('unexpected fallback'),
      reasoningLevels: (_, _) => ['none'],
      supportsAgentTools: (_, _, _) => true,
      requestAgentTools: (_, plan, _) async {
        plans.add(plan);
        if (denyNext) {
          denyNext = false;
          return null;
        }
        return () async => decisions.removeAt(0);
      },
    )..selected = _choice;
    await t.pumpWidget(
      ModelScope(
        session: session,
        child: CampusApp(workspace: mobileWorkspace()),
      ),
    );
    await _press(t, '模型对话');
    await t.enterText(find.byType(TextField), _goal);
    if (native) {
      await button(t, '添加资料或工具');
      await _press(t, '推理强度');
      await _press(t, '关闭');
    }
    await _continuous(t);
  }

  Future<void> calculationOnly(WidgetTester t) async {
    await button(t, _edit);
    for (final tool in TaskTool.values) {
      if (tool != TaskTool.calculate) await _press(t, tool.label);
    }
    await tap(t, '确定');
    expect(find.textContaining('1/4 · 不带记忆'), findsOneWidget);
    expect(prompts, isEmpty);
    expect(plans, isEmpty);
  }

  test('all nonempty scopes keep web paired and preserve order', () {
    for (var mask = 1; mask < 16; mask++) {
      final installed = TaskTool.catalogue({
        for (final (i, group) in TaskTool.values.indexed.toList().reversed)
          if (mask & (1 << i) != 0) group,
      });
      expect(installed.keys, [
        if (mask.isOdd) ...['search', 'read_page'],
        if (mask & 2 != 0) 'document',
        if (mask & 4 != 0) 'calculate',
        if (mask & 8 != 0) 'ask',
      ]);
    }
  });

  testWidgets('text route excludes disabled proposals even after revision', (
    t,
  ) async {
    await setup(t);
    await calculationOnly(t);
    answers.addAll([
      'USE search\n价格',
      'USE read_page\n1.2',
      'USE calculate\n7-3',
    ]);
    await button(t, '核对发送');
    expect(find.byTooltip(_edit), findsNothing);
    expect(find.text('已暂停'), findsOneWidget);
    await _press(t, '连续任务 · 0 步');
    expect(find.text('本次可用工具 · 计算'), findsOneWidget);
    await _press(t, '补充要求');
    await t.enterText(find.byType(TextField).last, '允许搜索');
    await _press(t, '核对要求');
    await _press(t, '仅加入本次任务');
    await _press(t, '核对并继续');
    expect(find.text('已暂停'), findsOneWidget);
    await _press(t, '核对并继续');
    expect(find.text('计算表达式'), findsOneWidget);
    expect(prompts, hasLength(3));
    for (final prompt in prompts) {
      expect(prompt, contains('"calculate"'));
      expect(prompt, isNot(matches('"search"|"read_page"|"document"|"ask"')));
    }
    expect(plans, isEmpty);
  });

  testWidgets('native route rechecks the exact subset on every step', (
    t,
  ) async {
    await setup(t, native: true);
    await calculationOnly(t);
    decisions.addAll([
      (id: 'call_1', tool: 'document', argument: '报价', answer: null),
      (id: 'call_2', tool: 'calculate', argument: '7-3', answer: null),
      (id: null, tool: null, argument: null, answer: '差值为四'),
    ]);
    await button(t, '核对发送');
    expect(find.text('已暂停'), findsOneWidget);
    await _press(t, '核对并继续');
    await _press(t, '计算表达式');
    await _press(t, '核对结果并继续');
    expect(find.text('差值为四'), findsOneWidget);
    expect(plans, hasLength(3));
    expect(plans.last.calls.single.tool, 'calculate');
    for (final plan in plans) {
      expect(plan.tools, ['calculate']);
    }
    expect(prompts, isEmpty);
    await _continuous(t);
    expect(find.textContaining('已选 4/4'), findsOneWidget);
  });

  testWidgets('narrow picker cancels, blocks empty and restores defaults', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 520);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await setup(t);
    await calculationOnly(t);
    await button(t, _edit);
    await _press(t, '计算');
    expect(
      t.widget<FilledButton>(find.widgetWithText(FilledButton, '确定')).onPressed,
      isNull,
    );
    await tap(t, '取消');
    expect(find.textContaining('工具 1/4'), findsOneWidget);
    await button(t, _edit);
    await tap(t, '恢复默认');
    await tap(t, '确定');
    expect(find.textContaining('工具 4/4'), findsOneWidget);
    expect(prompts, isEmpty);
  });

  testWidgets(
    'same draft keeps its subset, other threads and single calls do not',
    (t) async {
      await setup(t);
      await calculationOnly(t);
      await button(t, '新对话');
      expect(find.byTooltip(_edit), findsNothing);
      await _continuous(t);
      expect(find.textContaining('工具 4/4'), findsOneWidget);
      await button(t, '历史对话');
      await _press(t, _goal);
      expect(find.textContaining('工具 1/4'), findsOneWidget);
      await button(t, '添加资料或工具');
      await _press(t, '让 AI 选工具');
      expect(find.byTooltip(_edit), findsNothing);
      await _continuous(t);
      expect(find.textContaining('工具 4/4'), findsOneWidget);
    },
  );

  testWidgets('selection changes invalidate an open picker', (t) async {
    await setup(t);
    await button(t, _edit);
    await _press(t, '计算');
    session.selected = second;
    session.selected = _choice;
    await tap(t, '确定');
    expect(find.textContaining('工具 4/4'), findsOneWidget);
    await button(t, '核对发送');
    expect(plans, isEmpty);
    expect(prompts, isEmpty);
  });

  testWidgets('invalid goals keep the subset, removing the mode resets it', (
    t,
  ) async {
    await setup(t);
    await calculationOnly(t);
    await t.enterText(find.byType(TextField), 'https://example.invalid');
    await button(t, '核对发送');
    expect(find.textContaining('工具 1/4'), findsOneWidget);
    expect(prompts, isEmpty);
    expect(plans, isEmpty);
    final chip = t.widget<InputChip>(find.byType(InputChip));
    chip.onDeleted!();
    await t.pumpAndSettle();
    expect(find.byTooltip(_edit), findsNothing);
    await _continuous(t);
    expect(find.textContaining('工具 4/4'), findsOneWidget);
    expect(find.text('https://example.invalid'), findsOneWidget);
  });

  testWidgets('native consent declined never widens the retry', (t) async {
    await setup(t, native: true);
    await calculationOnly(t);
    decisions.add((id: null, tool: null, argument: null, answer: '完成'));
    denyNext = true;
    await button(t, '核对发送');
    expect(find.text('已暂停'), findsOneWidget);
    expect(find.byTooltip(_edit), findsNothing);
    await _press(t, '核对并继续');
    expect(plans, hasLength(2));
    expect(plans.every((p) => p.tools.single == 'calculate'), isTrue);
    expect(prompts, isEmpty);
  });
}
