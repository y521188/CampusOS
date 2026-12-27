import 'dart:async';
import 'dart:convert';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/services/prompt_library.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.campusos/chat-archive');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const choice = (provider: 'deepseek', model: 'deepseek-flash', account: null);
  late PromptLibrary store;
  final files = <String, Map<String, Object>>{};
  final calls = <MethodCall>[];
  var revision = 0;
  setUp(() {
    store = promptLibrary(choice);
    files.clear();
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final args = call.arguments as Map;
      final scope = jsonEncode([
        args['provider'],
        args['model'],
        args['account'],
      ]);
      final file = files[scope] ?? {'revision': ''};
      if (call.method == 'loadPrompts') return file;
      if (call.method != 'savePrompts' ||
          args['revision'] != file['revision']) {
        throw PlatformException(code: 'stale');
      }
      final next = (++revision).toRadixString(16).padLeft(64, '0');
      files[scope] = {'revision': next, 'data': args['data']};
      return {'revision': next};
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('manual inert text, name-first search and exact fresh read', () async {
    await expectLater(store.create('名称', '内容'), throwsStateError);
    expect(calls, isEmpty);
    await store.load();
    await store.create('评分', '根据报价写摘要');
    await store.create('检查报价', '核对发票');
    await store.create(' 报价单 ', '比较两份报价。\n列出差异。');
    final found = store.search('/报价');
    expect(found.map((p) => p.name), ['报价单', '检查报价', '评分']);
    expect(() => found.clear(), throwsUnsupportedError);
    expect(calls, hasLength(4));
    expect(await store.readForDraft(found.first), '比较两份报价。\n列出差异。');
    expect(calls.last.method, 'loadPrompts');
    final reopened = promptLibrary(choice);
    await reopened.load();
    expect(reopened.items, hasLength(3));
    await reopened.edit(reopened.items.first, '概述', '精简');
    await reopened.remove(reopened.items.last);
    await store.load();
    expect(store.items.map((p) => p.name), ['概述', '检查报价']);
    expect(
      calls.every((c) => ['loadPrompts', 'savePrompts'].contains(c.method)),
      isTrue,
    );
  });

  test(
    'independent model and account, never resolve foreign or deleted items',
    () async {
      final a = promptLibrary((
        provider: 'cloudflare',
        model: 'demo',
        account: 'a' * 32,
      ));
      await a.load();
      await a.create('说明', '私有模板');
      final item = a.items.single;
      for (final choice in [
        (provider: 'cloudflare', model: 'demo', account: 'b' * 32),
        (provider: 'cloudflare', model: 'other', account: 'a' * 32),
        (provider: 'qwen', model: 'demo', account: null),
      ]) {
        final b = promptLibrary(choice);
        await b.load();
        expect(b.items, isEmpty);
        await expectLater(b.readForDraft(item), throwsStateError);
      }
      await a.remove(item);
      await expectLater(a.edit(item, '恢复', '不可恢复'), throwsStateError);
      await a.load();
      expect(a.items, isEmpty);
    },
  );

  test('concurrent snapshots cannot undo edits or send stale text', () async {
    await store.load();
    await store.create('清单', '旧版');
    final reader = promptLibrary(choice), writer = promptLibrary(choice);
    await reader.load();
    await writer.load();
    final old = store.items.first;
    await store.edit(old, '清单', '当前版本');
    await expectLater(store.remove(old), throwsStateError);
    await expectLater(
      reader.readForDraft(reader.items.first),
      throwsStateError,
    );
    await expectLater(writer.remove(writer.items.first), throwsStateError);
    expect(reader.items, isEmpty);
    expect(writer.items, isEmpty);
    await store.load();
    expect(store.items.single.text, '当前版本');
  });

  test(
    'invalid records, duplicate names and protected text do not write',
    () async {
      await store.load();
      await store.create('Review', '摘要');
      await expectLater(store.create('review', '摘要'), throwsFormatException);
      for (final value in ['/save', 'a\nb', '下' * 33, '\u202e隐藏']) {
        expect(PromptLibrary.validName(value), isFalse);
        await expectLater(store.create(value, '摘要'), throwsFormatException);
      }
      for (final value in [
        '',
        '密码：示例',
        'https://example.org',
        '\uD800',
        '标题\u2028隐藏',
        'token=demo',
        '例' * 1601,
      ]) {
        expect(PromptLibrary.validText(value), isFalse);
        await expectLater(store.create('标题', value), throwsFormatException);
      }
      expect(calls, hasLength(2));
      for (final data in [
        '{}',
        '{"version":2,"items":[]}',
        '{"version":1,"items":[],"chats":[]}',
        '{"version":1,"items":[{"name":"名称","text":"无效","role":"system"}]}',
      ]) {
        files.values.first['data'] = utf8.encode(data);
        await expectLater(store.load(), throwsStateError);
        await expectLater(store.create('覆盖', '摘要'), throwsStateError);
        expect(calls.last.method, 'loadPrompts');
      }
    },
  );

  test('close makes pending selections inert, no concurrent write', () async {
    await store.load();
    await store.create('指令', '草稿');
    final pending = Completer<dynamic>();
    messenger.setMockMethodCallHandler(channel, (_) => pending.future);
    final read = store.readForDraft(store.items.single);
    await expectLater(store.create('另一条', '正文'), throwsStateError);
    store.close();
    pending.complete(files.values.first);
    await expectLater(read, throwsStateError);
    await expectLater(store.load(), throwsStateError);
    expect(store.items, isEmpty);
  });
}
