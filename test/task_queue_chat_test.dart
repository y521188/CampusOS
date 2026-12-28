import 'dart:convert';

import 'package:campusos/main.dart';
import 'package:campusos/presentation/design.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show button;
import 'task_inbox_test.dart' show pressInbox;

void main() {
  const goal = '每人节省了多少钱？';
  const choice = (provider: 'deepseek', model: 'deepseek-flash', account: null);
  final approved = <Map>[];
  final sent = <Map>[];
  List<int>? bytes;
  String version = '';
  final field = find.byType(TextField).last;
  Future<void> boot(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    final app = configuredCampusApp(
      ValueNotifier(ThemeMode.light),
      ValueNotifier(CampusStyle.simple),
    ) as ModelScope;
    app.session.selected = choice;
    await t.pumpWidget(app);
    await pressInbox(t, '模型对话');
  }

  Future<void> menu(WidgetTester t, String name) async {
    await button(t, '添加资料或工具');
    await pressInbox(t, name);
  }

  Future<void> setup(WidgetTester t) async {
    bytes = null;
    version = '';
    approved.clear();
    sent.clear();
    void channel(String name, Future<dynamic> Function(MethodCall) handler) {
      final bus = t.binding.defaultBinaryMessenger;
      final key = MethodChannel('org.campusos/$name');
      bus.setMockMethodCallHandler(key, handler);
      addTearDown(() => bus.setMockMethodCallHandler(key, null));
    }

    channel('chat-archive', (call) async {
      if (call.method == 'saveTasks') {
        expect(call.arguments['revision'], version);
        version = '${version}v';
        bytes = call.arguments['data'];
      }
      return call.method.endsWith('Tasks')
          ? {'revision': version, 'data': ?bytes}
          : {'revision': ''};
    });
    channel('consent', (call) async {
      approved.add(call.arguments);
      return 'receipt-for-test-${approved.length}';
    });
    channel('approved_model', (call) async {
      if (call.method != 'ask') return null;
      sent.add(call.arguments);
      return sent.length == 1
          ? {'id': 'call_1', 'name': 'calculate', 'value': '(1680-1180)/2'}
          : {'answer': '每人节省 250 元。'};
    });
    await boot(t);
    await t.enterText(field, goal);
    await menu(t, '推理强度');
    await pressInbox(t, '关闭');
    await menu(t, '连续任务');
    await button(t, '选择本次任务可用工具');
    await pressInbox(t, '联网搜索和网页阅读');
    await pressInbox(t, '读取文档');
    await pressInbox(t, '确定');
    await button(t, '核对发送');
    expect(approved, hasLength(1));
  }

  testWidgets(
    'restarts with results and gets another grant before continuing',
    (t) async {
      await setup(t);
      await pressInbox(t, '计算表达式');
      await pressInbox(t, '补充要求');
      await t.enterText(field, '请保留单位');
      await pressInbox(t, '核对要求');
      await pressInbox(t, '仅加入本次任务');
      await boot(t);
      expect(utf8.decode(bytes!), isNot(contains('receipt-for-test')));
      await menu(t, '任务队列');
      await pressInbox(t, goal);
      expect(find.textContaining('请保留单位'), findsOneWidget);
      expect(find.text('可用工具 · 计算、向你提问'), findsOneWidget);
      await pressInbox(t, '恢复到对话');
      expect(find.text('已暂停'), findsOneWidget);
      expect(approved, hasLength(1));
      expect(sent, hasLength(1));
      await pressInbox(t, '核对结果并继续');
      expect(approved.last['allowed'], 'ask,calculate');
      expect(approved.last['id0'], 'call_1');
      expect(approved.last['revision0'], '请保留单位');
      expect(approved, hasLength(2));
      expect(find.text('每人节省 250 元。'), findsOneWidget);
      await menu(t, '任务队列');
      expect(find.text('暂无待继续的任务'), findsOneWidget);
    },
  );

  testWidgets('background pauses without persisting a pending action', (
    t,
  ) async {
    await setup(t);
    for (final state in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(state);
    }
    await t.pumpAndSettle();
    expect(find.text('已暂停'), findsOneWidget);
    expect(utf8.decode(bytes!), isNot(contains('call_1')));
    await boot(t);
    await menu(t, '任务队列');
    await pressInbox(t, goal);
    await pressInbox(t, '恢复到对话');
    expect(find.text('计算表达式'), findsNothing);
    await pressInbox(t, '停止并接管');
    expect(approved, hasLength(1));
    expect(find.text(goal), findsOneWidget);
    await menu(t, '任务队列');
    expect(find.text('暂无待继续的任务'), findsOneWidget);
  });

  testWidgets('a replacement draft wins over a queued goal', (t) async {
    await setup(t);
    await t.pageBack();
    await t.pumpAndSettle();
    await pressInbox(t, '模型对话');
    await t.enterText(field, '另一份草稿');
    await menu(t, '任务队列');
    await pressInbox(t, goal);
    await pressInbox(t, '恢复到对话');
    expect(find.text('另一份草稿'), findsOneWidget);
    expect(find.textContaining('原对话有其他草稿'), findsOneWidget);
    expect(approved, hasLength(1));
  });
}
