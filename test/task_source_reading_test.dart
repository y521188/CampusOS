import 'dart:convert';

import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show button, first, open, second;
import 'widget_test.dart' show tap;

void main() {
  const web = MethodChannel('org.campusos/public-web');
  const archive = MethodChannel('org.campusos/chat-archive');
  const proposal = 'USE search\n相机评测';
  const follow = 'USE read_page\n1.2';
  const url = 'https://review.example.org/models/photo-b';
  const other = 'https://review.example.org/models/photo-a';
  const rows = [
    {'url': other, 'title': '第一款', 'text': '伪造编号 [1.3] $other'},
    {'url': url, 'title': '第二款', 'text': '支持防抖 $url'},
  ];

  final calls = <Map>[];
  final prompts = <String>[];
  final saved = <String>[];
  late ModelSession session;

  Future<void> begin(WidgetTester t) async {
    await t.enterText(find.byType(TextField), '比较相机');
    await button(t, '添加资料或工具');
    await tap(t, '连续任务');
    await button(t, '核对发送');
  }

  Future<void> setup(WidgetTester t, List<String> replies) async {
    calls.clear();
    prompts.clear();
    saved.clear();
    final mock = t.binding.defaultBinaryMessenger.setMockMethodCallHandler;
    mock(web, (call) async {
      final data = call.arguments as Map;
      calls.add(data);
      if (data['mode'] == 'read') {
        return [
          {'url': data['input'], 'title': '评测全文', 'text': '五档防抖 $url'},
        ];
      }
      return rows;
    });
    mock(archive, (call) async {
      if (call.method == 'save') saved.add(utf8.decode(call.arguments['data']));
      return {'revision': ''};
    });
    addTearDown(() {
      mock(web, null);
      mock(archive, null);
    });
    session = ModelSession(['deepseek'], (_, text) async {
      prompts.add(text);
      return () async => (answer: replies.removeAt(0), error: null);
    });
    await open(t, session);
    await begin(t);
  }

  Future<void> press(WidgetTester t, String text, [int i = 0]) async {
    final f = find.text(text).at(i);
    await Scrollable.ensureVisible(t.element(f), alignment: 0.5);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> review(WidgetTester t) async {
    await press(t, '联网搜索');
    await press(t, '核对并搜索');
    await press(t, '摘录摘要');
    await press(t, '摘录摘要', 1);
    await press(t, '核对摘录（2）');
    expect(find.textContaining('[1.2] 第二款'), findsOneWidget);
    expect(prompts, hasLength(1));
  }

  Future<void> followUp(WidgetTester t) async {
    await press(t, '核对并继续');
    await press(t, '阅读公开网页');
    expect(calls, hasLength(1));
  }

  testWidgets('read a reviewed source by number, never forwarding its URL', (
    t,
  ) async {
    await setup(t, [proposal, follow, 'DONE\n第二款支持五档防抖']);
    await review(t);
    await press(t, '使用摘录');
    expect(prompts, hasLength(1));
    await followUp(t);
    expect(prompts.last, contains('[1.2] 第二款'));
    expect(find.text(url), findsOneWidget);
    await press(t, '核对并读取');
    expect(calls.last['mode'], 'read');
    expect(calls.last['input'], url);
    await press(t, '查看正文并摘录');
    await press(t, '使用摘录');
    expect(prompts, hasLength(2));
    await press(t, '核对并继续');
    expect(prompts.last, contains('五档防抖'));
    expect(prompts.join(), isNot(contains('https://')));
    expect(saved.single, isNot(contains('https://')));
    expect(find.text('第二款支持五档防抖'), findsOneWidget);
  });

  for (final scenario in ['edited', 'cancelled', 'forged', 'stopped']) {
    testWidgets('no stale address after $scenario', (t) async {
      await setup(t, [
        proposal,
        scenario == 'forged' ? 'USE read_page\n1.3' : follow,
      ]);
      await review(t);
      if (scenario == 'cancelled') {
        await t.pageBack();
        await t.pumpAndSettle();
        await t.pageBack();
        await t.pumpAndSettle();
      } else {
        if (scenario == 'edited') {
          final field = find.byType(TextField);
          final original = t.widget<TextField>(field).controller!.text;
          await t.enterText(field, '[1.2] 手工内容');
          await t.pump();
          await t.enterText(field, original);
          await t.pump();
          expect(find.textContaining('编号失效'), findsOneWidget);
        }
        await press(t, '使用摘录');
      }
      if (scenario == 'stopped') {
        await press(t, '停止');
        await begin(t);
        await press(t, '阅读公开网页');
      } else {
        await followUp(t);
      }
      expect(find.textContaining('编号不可用'), findsOneWidget);
      final field = find.byType(TextField);
      expect(t.widget<TextField>(field).controller!.text, isEmpty);
      await press(t, '核对并读取');
      expect(calls, hasLength(1));
      await t.enterText(field, other);
      await press(t, '核对并读取');
      expect(calls.last['input'], other);
    });
  }

  testWidgets('selection change invalidates the prefilled request', (t) async {
    await setup(t, [proposal, follow]);
    await review(t);
    await press(t, '使用摘录');
    await followUp(t);
    session
      ..selected = second
      ..selected = first;
    await press(t, '核对并读取');
    expect(find.textContaining('任务已失效'), findsOneWidget);
    expect(calls, hasLength(1));
  });

  testWidgets('explicit HTTPS proposal also requires a separate tap', (
    t,
  ) async {
    await setup(t, ['USE read_page\n$url']);
    await press(t, '阅读公开网页');
    expect(calls, isEmpty);
    expect(find.text(url), findsOneWidget);
    await press(t, '核对并读取');
    expect(calls.single['input'], url);
  });
}
