import 'dart:convert';

import 'package:campusos/bootstrap.dart';

import 'package:campusos/external/model_api.dart';
import 'package:campusos/services/reasoning_options.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.campusos/approved_model');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const dummy = 'example-only';
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('explicit reasoning levels match the approved text request', () async {
    const consent = MethodChannel('org.campusos/consent');
    const question = '报价\n"12"';
    addTearDown(() => messenger.setMockMethodCallHandler(consent, null));
    for (final (provider, model) in [
      ('deepseek', 'deepseek-flash'),
      ('deepseek', 'deepseek-v4-flash'),
      ('deepseek', 'deepseek-v4-pro'),
      ('openai', 'gpt-5.4'),
      ('openai', 'gpt-5.4-2026-03-05'),
    ]) {
      final choice = (provider: provider, model: model, account: null);
      final levels = reasoningLevels(provider, model);
      expect(
        levels,
        provider == 'deepseek'
            ? ['none', 'low', 'high', 'max']
            : ['none', 'low', 'medium', 'high', 'xhigh'],
      );
      for (final effort in <String?>[null, ...levels]) {
        final events = <String>[];
        messenger.setMockMethodCallHandler(consent, (call) async {
          events.add(call.method);
          expect(call.arguments, {
            'provider': provider,
            'model': model,
            'question': question,
            'account': null,
            'effort': ?effort,
          });
          return dummy;
        });
        messenger.setMockMethodCallHandler(channel, (call) async {
          events.add(call.method);
          final args = call.arguments as Map;
          expect(args.containsKey('effort'), effort != null);
          expect(args['effort'], effort);
          expect(
            jsonDecode(args['body']),
            provider == 'openai'
                ? {
                    'model': model,
                    'input': question,
                    'store': false,
                    if (effort != null) 'reasoning': {'effort': effort},
                  }
                : {
                    'model': model,
                    'messages': [
                      {'role': 'user', 'content': question},
                    ],
                    if (effort == 'none')
                      'thinking': {'type': 'disabled'}
                    else
                      'reasoning_effort': ?effort,
                  },
          );
          return 'ok';
        });
        final send = effort == null
            ? await approveModelText(choice, question)
            : await approveModelWithEffort(choice, question, effort);
        expect(events, ['confirmText']);
        expect((await send!()).answer, 'ok');
        expect((await send()).error, 'denied');
        expect(events, ['confirmText', 'ask']);
      }
    }
  });

  test('unlisted combinations never prompt or downgrade', () async {
    const consent = MethodChannel('org.campusos/consent');
    var calls = 0;
    addTearDown(() => messenger.setMockMethodCallHandler(consent, null));
    messenger.setMockMethodCallHandler(consent, (_) async {
      calls++;
      return null;
    });
    expect(reasoningLevels('openRouter', 'gpt-5.4'), isEmpty);
    expect(reasoningLevels('openai', 'gpt-5.4-pro'), isEmpty);
    for (final (p, m, e) in [
      ('deepseek', 'deepseek-flash', 'medium'),
      ('openai', 'gpt-5.4', 'max'),
      ('openai', 'gpt-5.4-pro', 'high'),
      ('openRouter', 'gpt-5.4', 'high'),
      ('deepseek', 'deepseek-v4-pro', ''),
    ]) {
      final send = await approveModelWithEffort(
        (provider: p, model: m, account: null),
        'test',
        e,
      );
      expect((await send!()).error, 'invalid');
    }
    expect(calls, 0);
  });

  test('app composition uses only the native one-shot grant', () async {
    const consent = MethodChannel('org.campusos/consent');
    const choice = (provider: 'deepseek', model: 'example', account: null);
    var sent = 0;
    addTearDown(() => messenger.setMockMethodCallHandler(consent, null));
    messenger.setMockMethodCallHandler(consent, (call) async {
      expect(call.method, 'confirmText');
      expect(call.arguments['model'], choice.model);
      return call.arguments['question'] == 'hello' ? 'temporary-receipt' : null;
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent++;
      expect(call.arguments['key'], 'temporary-receipt');
      expect(call.arguments['body'], contains('hello'));
      return 'ok';
    });
    expect(await approveModelText(choice, 'cancel'), isNull);
    final send = await approveModelText(choice, 'hello');
    expect(sent, 0);
    expect((await send!()).answer, 'ok');
    expect((await send()).error, 'denied');
    expect(sent, 1);
  });

  test('four protocols, provider binding and no key in prompts', () async {
    for (final provider in Provider.values) {
      final api = ModelApi(
        provider,
        'example',
        (p, m, q, a) async => p == provider && q == '题目' ? dummy : null,
        account: provider == Provider.cloudflare ? 'a' * 32 : null,
      );
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        expect(args['provider'], provider.name);
        expect(args['key'], dummy);
        expect(args['body'], isNot(contains(dummy)));
        final body = jsonDecode(args['body']);
        switch (provider) {
          case Provider.openai:
            expect(body['store'], false);
            return 'ok';
          case Provider.anthropic:
            expect(body['max_tokens'], 2048);
            return 'ok';
          case Provider.gemini:
            expect(body['contents'][0]['parts'][0]['text'], '题目');
            return 'ok';
          default:
            expect(body['messages'][0]['content'], '题目');
            return 'ok';
        }
      });
      expect(await api.ask('题目'), 'ok');
    }
  });
  test('no transport before approval, mask bad responses', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls++;
      throw PlatformException(code: 'unavailable');
    });
    final api = ModelApi(
      Provider.deepseek,
      'example',
      (p, m, q, a) async => q == 'no' ? null : dummy,
    );
    await expectLater(api.ask('no'), throwsA(ApiFailure.denied));
    await expectLater(
      api.ask('https://example.org'),
      throwsA(ApiFailure.invalid),
    );
    await expectLater(api.ask(dummy), throwsA(ApiFailure.denied));
    await expectLater(
      ModelApi(Provider.gemini, dummy, (p, m, q, a) async => dummy).ask('test'),
      throwsA(ApiFailure.denied),
    );
    await expectLater(
      ModelApi(
        Provider.cloudflare,
        'test',
        (p, m, q, a) async => a,
        account: 'b' * 32,
      ).ask('test'),
      throwsA(ApiFailure.denied),
    );
    expect(calls, 0);
    await expectLater(api.ask('question'), throwsA(ApiFailure.unavailable));
    expect(calls, 1);
    for (final bad in ['', ' ', dummy]) {
      messenger.setMockMethodCallHandler(channel, (call) async => bad);
      await expectLater(api.ask('question'), throwsA(ApiFailure.unavailable));
    }
  });
}
