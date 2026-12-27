import 'package:campusos/presentation/mcp_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'native_tool_card_test.dart' show press;
import 'mcp_session_test.dart' show reply, endpoint;

void main() {
  const channel = MethodChannel('org.campusos/mcp');
  final events = <MethodCall>[];
  setUp(() {
    events.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          events.add(call);
          if (call.method == 'list') return reply();
          if (call.method == 'call') return '每件 30 元';
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  for (final manual in [false, true]) {
    testWidgets('one scoped tool and a fresh call, manual $manual', (t) async {
      final turns = <String>[];
      await t.pumpWidget(
        MaterialApp(
          home: McpPanel(
            current: () => true,
            prepare: (text) async {
              turns.add(text);
              return () async =>
                  turns.length == 1 ? 'USE mcp\n{"q":"笔记本"}' : 'DONE\n单价 30 元';
            },
          ),
        ),
      );
      await t.enterText(find.byType(TextField), endpoint);
      await press(t, '核对地址并获取列表');
      await press(t, 'quote');
      if (manual) await press(t, '手动填写 JSON 参数');
      await t.enterText(
        find.byType(TextField),
        manual ? '{"q":"笔记本"}' : '查笔记本的单价',
      );
      expect(events.map((c) => c.method), ['list']);
      if (!manual) {
        await press(t, '请模型规划');
        expect(events, hasLength(1));
        expect(turns.single, isNot(contains(endpoint)));
      }
      await press(t, manual ? '核对并调用' : '核对外部调用');
      expect(events.map((c) => c.method), ['list', 'call']);
      expect(events.last.arguments['fields'], {'q': '笔记本'});
      expect(find.textContaining('每件 30 元'), findsOneWidget);
      if (!manual) {
        await press(t, '核对结果并继续');
        expect(turns.last, contains('每件 30 元'));
        expect(find.text('单价 30 元'), findsOneWidget);
      } else {
        expect(turns, isEmpty);
      }
      await press(t, '断开连接');
      expect(events.last.method, 'close');
      expect(t.takeException(), isNull);
    });
  }
}
