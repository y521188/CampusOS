import 'package:campusos/bootstrap.dart';

import 'dart:convert';

import 'package:campusos/external/model_api.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.campusos/approved_model');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const dummy = 'example-only';
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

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
      return '{"choices":[{"finish_reason":"stop","message":{"role":"assistant","content":"ok"}}]}';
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
            return '{"status":"completed","output":[{"type":"message","status":"completed","role":"assistant","content":[{"type":"output_text","text":"ok"}]}]}';
          case Provider.anthropic:
            expect(body['max_tokens'], 2048);
            return '{"role":"assistant","stop_reason":"end_turn","content":[{"type":"thinking","text":"hidden"},{"type":"text","text":"ok"}]}';
          case Provider.gemini:
            expect(body['contents'][0]['parts'][0]['text'], '题目');
            return '{"candidates":[{"finishReason":"STOP","content":{"role":"model","parts":[{"text":"ok"}]}}]}';
          default:
            expect(body['messages'][0]['content'], '题目');
            return '{"choices":[{"finish_reason":"stop","message":{"role":"assistant","content":"ok"}}]}';
        }
      });
      expect(await api.ask('题目'), 'ok');
    }
  });
  test('no transport before approval, mask bad responses', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls++;
      return 'internal data';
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
    for (final bad in [
      '{"choices":[{"message":{"role":"assistant","content":"ok"}}]}',
      '{"choices":[{"finish_reason":"completed","message":{"role":"assistant","content":"ok"}}]}',
      '{"choices":[{"finish_reason":"length","message":{"content":"cut"}}]}',
      '{"error":{},"choices":[{"message":{"content":"ok"}}]}',
    ]) {
      messenger.setMockMethodCallHandler(channel, (call) async => bad);
      await expectLater(api.ask('question'), throwsA(ApiFailure.unavailable));
    }
  });
}
