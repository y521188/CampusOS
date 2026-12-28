import 'dart:async';
import 'dart:convert';

import 'package:campusos/services/mcp_session.dart';
import 'package:flutter_test/flutter_test.dart';

const endpoint = 'https://example.org/mcp';
Map reply([String ref = 'local-ref']) => {
  'connection': ref,
  'tools': [
    {
      'name': 'quote',
      'description': '示例',
      'schema': jsonEncode({
        'type': 'object',
        'properties': {
          'q': {'type': 'string'},
          'n': {'type': 'integer'},
        },
        'required': ['q'],
      }),
    },
  ],
};

void main() {
  test('catalogue is scoped, arguments are typed and the task exposes no opaque id or endpoint', () async {
    final events = <String>[];
    final client = McpSession((method, args) async {
      events.add(method);
      if (method == 'list') {
        expect(args['url'], endpoint);
        return reply();
      }
      if (method == 'call') {
        expect(args['connection'], 'local-ref');
        expect(args['name'], 'quote');
        expect(args['fields'], {'q': 'book', 'n': 3});
        return '结果';
      }
      return null;
    }, () => true);
    expect(await client.connect(endpoint), isTrue);
    final tool = client.tools.single;
    final run = tool.task('查询价格', () => true);
    await run.plan((text) async {
      expect(text, isNot(contains('local-ref')));
      expect(text, isNot(contains('https://')));
      return () async => 'USE mcp\n{"q":"book","n":3}';
    });
    expect(events, ['list']);
    final shown = run.proposal!;
    await run.confirm(shown, () => client.call(tool, shown.argument));
    expect(run.results.single.text, '结果');
    expect(events, ['list', 'call']);
    client.close();
    expect(events.last, 'close');
    await expectLater(client.call(tool, '{}'), throwsStateError);
  });

  test(
    'malformed, missing, ambiguous or private fields do not dispatch',
    () async {
      var calls = 0;
      final client = McpSession((method, args) async {
        calls++;
        return reply();
      }, () => true);
      await expectLater(
        client.connect('https://example.org/?token=private'),
        throwsFormatException,
      );
      await client.connect(endpoint);
      final tool = client.tools.single;
      for (final bad in [
        '[]',
        '{}',
        '{"q":5}',
        '{"q":"x","q":"y"}',
        '{"q":"x","n":true}',
        '{"q":"密码：示例"}',
        '{"q":"x","other":"v"}',
      ]) {
        await expectLater(client.call(tool, bad), throwsFormatException);
      }
      expect(calls, 1);
      expect(tool.arguments(' { "q" : "a b" } '), {'q': 'a b'});
    },
  );

  test('late connections are retired, pending work cannot overlap', () async {
    final gate = Completer<Object?>();
    final events = <String>[];
    final client = McpSession((method, args) async {
      events.add(method);
      return method == 'list' ? gate.future : null;
    }, () => true);
    final pending = client.connect(endpoint);
    await expectLater(client.connect(endpoint), throwsStateError);
    client.close();
    gate.complete(reply());
    expect(await pending, isFalse);
    expect(events, ['list', 'cancel', 'close']);
    expect(client.tools, isEmpty);
  });

  test(
    'a different conversation cannot reuse a grant or inject its response',
    () async {
      var current = true;
      var sent = 0;
      final client = McpSession((method, args) async {
        if (method == 'list') return reply();
        if (method == 'call') {
          sent++;
          current = false;
          return 'late';
        }
        return null;
      }, () => current);
      await client.connect(endpoint);
      final other = McpSession((_, _) async => reply('different'), () => true);
      await other.connect(endpoint);
      await expectLater(
        client.call(other.tools.single, '{"q":"a"}'),
        throwsStateError,
      );
      expect(await client.call(client.tools.single, '{"q":"a"}'), isNull);
      expect(client.active, isFalse);
      expect(sent, 1);
    },
  );
}
