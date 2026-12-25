import 'dart:convert';

import 'package:campusos/presentation/chat_archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('org.campusos/chat-archive');
  final bus =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final chats = [
    ArchivedChat(id: 'one', effort: 'high', turns: ['第一课', '求导法则']),
    ArchivedChat(id: 'two', effort: 'none', turns: ['第二课', 'Waves']),
  ];
  final storage = <String, Map>{};
  var fail = false;
  var revision = 0;
  LocalArchive create() => LocalArchive('deepseek', 'example', null);
  setUp(() {
    storage.clear();
    fail = false;
    revision = 0;
    bus.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final id = jsonEncode([args['provider'], args['model'], args['account']]);
      final value = storage[id] ?? {'revision': ''};
      if (call.method == 'load') return value;
      expect(call.method, 'save');
      if (fail || args['revision'] != value['revision']) {
        throw PlatformException(code: 'unavailable');
      }
      return storage[id] = {
        'revision': (++revision).toString(),
        'data': args['data'],
      };
    });
  });
  tearDown(() => bus.setMockMethodCallHandler(channel, null));

  test('only complete pairs persist, per scope, and stale clients cannot restore deletes', () async {
    final client = create();
    await expectLater(client.save(chats), throwsStateError);
    expect(await client.load(), isEmpty);
    await client.save(chats);
    final reopened = create();
    final restored = await reopened.load();
    expect(restored.first.turns, chats.first.turns);
    expect(restored.last.effort, 'none');
    expect(await LocalArchive('deepseek', 'example2', null).load(), isEmpty);
    expect(await LocalArchive('qwen', 'example', null).load(), isEmpty);
    final cloud = LocalArchive('cloudflare', 'example', 'a' * 32);
    await cloud.load();
    await cloud.save(chats);
    expect(
      await LocalArchive('cloudflare', 'example', 'b' * 32).load(),
      isEmpty,
    );
    await expectLater(
      client.save([
        ArchivedChat(id: 'a', effort: 'high', turns: ['未完成']),
      ]),
      throwsFormatException,
    );
    await expectLater(
      client.save([...chats, chats.first]),
      throwsFormatException,
    );
    await client.save([]);
    await expectLater(reopened.save(chats), throwsA(isA<PlatformException>()));
    final refresh = reopened.load();
    await expectLater(reopened.save(chats), throwsStateError);
    expect(await refresh, isEmpty);
    expect(await create().load(), isEmpty);
  });

  test('failed write or invalid format keeps prior records and blocks blind overwrite', () async {
    final client = create();
    await client.load();
    await client.save(chats);
    fail = true;
    await expectLater(client.save([]), throwsA(isA<PlatformException>()));
    fail = false;
    expect(await client.load(), hasLength(2));
    storage.values.single['data'] = Uint8List.fromList([0xff]);
    await expectLater(client.load(), throwsFormatException);
    await expectLater(client.save([]), throwsStateError);
    await expectLater(client.forget('one'), throwsStateError);
    expect(revision, 1);
  });

  Future<void> open(
    WidgetTester t,
    LocalArchive archive, {
    Future<void> Function(String)? onDelete,
    void Function(String?)? opened,
  }) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final selected = await archive.manage(
                  context,
                  chats,
                  onDelete: onDelete ?? (_) async {},
                );
                opened?.call(selected);
              },
              child: const Text('历史'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('历史'));
    await t.pumpAndSettle();
  }

  testWidgets(
    'search answer body, cancel delete, confirm delete, restore by id',
    (t) async {
      String? selected;
      String? deleted;
      final client = create();
      await client.load();
      await client.save(chats);
      await open(
        t,
        client,
        opened: (v) => selected = v,
        onDelete: (id) async {
          deleted = id;
        },
      );
      await t.enterText(find.byType(TextField), 'waves');
      await t.pumpAndSettle();
      expect(find.text('第一课'), findsNothing);
      expect(find.text('第二课'), findsOneWidget);
      await t.tap(find.byTooltip('删除对话'));
      await t.pumpAndSettle();
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(deleted, isNull);
      expect(revision, 1);
      fail = true;
      await t.tap(find.byTooltip('删除对话'));
      await t.pumpAndSettle();
      await t.tap(find.text('确认删除'));
      await t.pumpAndSettle();
      expect(deleted, isNull);
      expect(find.text('第二课'), findsOneWidget);
      expect(revision, 1);
      fail = false;
      await t.tap(find.byTooltip('删除对话'));
      await t.pumpAndSettle();
      await t.tap(find.text('确认删除'));
      await t.pumpAndSettle();
      expect(deleted, 'two');
      expect((await create().load()).single.id, 'one');
      await expectLater(client.save(chats), throwsStateError);
      expect(find.text('没有匹配的对话'), findsOneWidget);
      await t.enterText(find.byType(TextField), '');
      await t.pumpAndSettle();
      await t.tap(find.text('第一课'));
      await t.pumpAndSettle();
      expect(selected, 'one');
    },
  );

  test(
    'failed delete keeps history and a queued save cannot resurrect it',
    () async {
      final client = create();
      await client.load();
      await client.save(chats);
      fail = true;
      await expectLater(
        client.forget('two'),
        throwsA(isA<PlatformException>()),
      );
      fail = false;
      expect(await create().load(), hasLength(2));
      final removal = client.forget('two');
      await expectLater(client.save(chats), throwsStateError);
      await removal;
      await client.forget('two');
      expect(revision, 2);
      expect((await create().load()).single.id, 'one');
    },
  );

  testWidgets(
    'manual memory survives restart, save failure and deletion are isolated',
    (t) async {
      final client = create();
      await client.load();
      await client.save(chats);
      await open(t, client);
      await t.tap(find.text('长期记忆'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '请逐步讲解');
      await t.tap(find.text('保存记忆'));
      await t.pumpAndSettle();
      final restored = create();
      expect(await restored.load(), hasLength(2));
      expect(restored.notes, ['请逐步讲解']);
      for (final blocked in [true, false]) {
        fail = blocked;
        await t.tap(find.byTooltip('删除记忆'));
        await t.pumpAndSettle();
        await t.tap(find.text('确认删除'));
        await t.pumpAndSettle();
        expect(client.notes.isNotEmpty, blocked);
      }
      expect(await restored.load(), hasLength(2));
      expect(restored.notes, isEmpty);
    },
  );
}
