import 'dart:convert';

import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show open, button, first, second;
import 'widget_test.dart' show tap;

void main() {
  final bus =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('org.campusos/chat-archive');
  final requests = <String>[];
  final field = find.byType(TextField);
  final branch = find.byTooltip('从这里新建对话');
  var writes = 0;
  var reject = false;
  Uint8List? saved;
  List chats() => jsonDecode(utf8.decode(saved!))['chats'] as List;
  ModelSession session() => ModelSession(['deepseek'], (_, q) async {
    requests.add(q);
    return () async => (answer: '回答${requests.length}', error: null);
  });
  Future<void> send(WidgetTester t, String question) async {
    await t.enterText(field, question);
    await button(t, '核对发送');
  }

  setUp(() {
    requests.clear();
    writes = 0;
    reject = false;
    saved = null;
    bus.setMockMethodCallHandler(channel, (call) async {
      final revision = writes == 0 ? '' : '$writes';
      if (call.method == 'load') return {'revision': revision, 'data': ?saved};
      if (reject) throw PlatformException(code: 'full');
      expect(call.arguments['revision'], revision);
      saved = call.arguments['data'] as Uint8List;
      return {'revision': '${++writes}'};
    });
  });
  tearDown(() => bus.setMockMethodCallHandler(channel, null));
  testWidgets('copy only through selected turn and retain source draft', (
    t,
  ) async {
    t.view.physicalSize = const Size(425, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await open(t, session());
    await send(t, '第一个问题');
    await send(t, '不带走的问题');
    await t.enterText(field, '原草稿');
    final older = branch.last;
    await t.ensureVisible(older);
    await t.pumpAndSettle();
    await t.tap(older);
    await t.pumpAndSettle();
    expect(find.textContaining('1 轮问答，'), findsOneWidget);
    await tap(t, '新建分支');
    expect(requests, hasLength(2));
    expect(find.text('原草稿'), findsNothing);
    expect(find.text('回答1'), findsOneWidget);
    expect(find.text('回答2'), findsNothing);
    expect(chats(), hasLength(2));
    expect(chats()[0]['id'], isNot(chats()[1]['id']));
    expect(chats()[0]['turns'], ['第一个问题', '回答1']);
    expect(chats()[1]['turns'], hasLength(4));
    expect(utf8.decode(saved!), isNot(contains('原草稿')));
    await send(t, '继续');
    expect(requests.last, contains('回答1'));
    expect(requests.last, isNot(contains('回答2')));
    await button(t, '历史对话');
    await t.tap(find.widgetWithText(ListTile, '第一个问题'));
    await t.pumpAndSettle();
    expect(find.text('原草稿'), findsOneWidget);
    expect(find.text('回答2'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await open(t, session());
    await button(t, '历史对话');
    expect(find.textContaining('分支 · 第 1 轮'), findsOneWidget);
  });
  testWidgets('disabled memory stays disabled and no automatic request', (
    t,
  ) async {
    await open(t, session());
    await tap(t, '带入记忆和最近问答');
    await send(t, '话题');
    await button(t, '从这里新建对话');
    await tap(t, '新建分支');
    expect(chats()[0]['useNotes'], false);
    await send(t, '独立问题');
    expect(requests, ['话题', '独立问题']);
  });
  testWidgets('cancel, failed save and stale selector preserve original', (
    t,
  ) async {
    final s = session();
    await open(t, s);
    await send(t, '问题');
    await t.enterText(field, '保留草稿');
    await button(t, '从这里新建对话');
    await tap(t, '取消');
    expect(writes, 1);
    reject = true;
    await button(t, '从这里新建对话');
    await tap(t, '新建分支');
    expect(find.textContaining('无法保存分支'), findsOneWidget);
    expect(find.text('保留草稿'), findsOneWidget);
    reject = false;
    await button(t, '从这里新建对话');
    s.selected = second;
    s.selected = first;
    await tap(t, '新建分支');
    expect(writes, 1);
    expect(find.text('保留草稿'), findsOneWidget);
    expect(chats(), hasLength(1));
  });
  testWidgets('temporary sessions cannot create saved branches', (t) async {
    bus.setMockMethodCallHandler(channel, null);
    await open(t, session());
    await send(t, '问题');
    expect(branch, findsNothing);
  });
}
