import 'dart:convert';

import 'package:campusos/presentation/model_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show open, button;
import 'widget_test.dart' show tap;

void main() {
  final bus =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('org.campusos/chat-archive');
  final prompts = <String>[];
  ModelSession session() => ModelSession(['deepseek'], (_, text) async {
    prompts.add(text);
    return () async => (answer: '先求导', error: null);
  });
  final field = find.byType(TextField);
  tearDown(() {
    prompts.clear();
    bus.setMockMethodCallHandler(channel, null);
  });

  testWidgets(
    'restore, search, toggle, forget and keep drafts out of the archive',
    (t) async {
      Uint8List? bytes;
      int revision = 0;
      bus.setMockMethodCallHandler(channel, (call) async {
        expect(call.arguments['model'], 'one');
        final previous = bytes == null ? '' : '$revision';
        if (call.method == 'load') {
          return {'revision': previous, 'data': ?bytes};
        }
        expect(call.arguments['revision'], previous);
        bytes = call.arguments['data'] as Uint8List;
        return {'revision': '${++revision}'};
      });
      await open(t, session());
      await button(t, '历史对话');
      await tap(t, '搜索历史与管理记忆');
      await tap(t, '长期记忆');
      await t.enterText(field.last, '喜欢分步讲解');
      await tap(t, '保存记忆');
      await t.pageBack();
      await t.pumpAndSettle();
      await t.enterText(field, '求极值');
      await button(t, '核对发送');
      expect(prompts.single, contains('喜欢分步讲解'));
      await t.enterText(field, '尚未发送');
      expect(utf8.decode(bytes!), isNot(contains('尚未发送')));
      await t.pumpWidget(const SizedBox());
      await open(t, session());
      await button(t, '历史对话');
      await tap(t, '搜索历史与管理记忆');
      await t.enterText(field.first, '求导');
      await t.pumpAndSettle();
      await tap(t, '求极值');
      expect(find.text('先求导'), findsOneWidget);
      await t.enterText(field, '然后呢');
      await button(t, '核对发送');
      expect(prompts.last, contains('先求导'));
      await tap(t, '带入记忆和最近问答');
      await t.enterText(field, '单独问');
      await button(t, '核对发送');
      expect(prompts.last, '单独问');
      expect(jsonDecode(utf8.decode(bytes!))['chats'][0]['useNotes'], isFalse);
      await button(t, '历史对话');
      await tap(t, '搜索历史与管理记忆');
      await button(t, '删除对话');
      await tap(t, '确认删除');
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('先求导'), findsNothing);
      expect(jsonDecode(utf8.decode(bytes!))['chats'], isEmpty);
      expect(jsonDecode(utf8.decode(bytes!))['notes'], ['喜欢分步讲解']);
    },
  );

  testWidgets('failed load never overwrites the encrypted history', (t) async {
    final operations = <String>[];
    bus.setMockMethodCallHandler(channel, (call) async {
      operations.add(call.method);
      throw PlatformException(code: 'archive_unavailable');
    });
    await open(t, session());
    expect(find.textContaining('临时对话'), findsOneWidget);
    await t.enterText(field, '新提问');
    await button(t, '核对发送');
    expect(prompts, ['新提问']);
    expect(operations, ['load']);
  });
}
