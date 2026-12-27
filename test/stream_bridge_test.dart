import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:campusos/bootstrap.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.campusos/approved_model');
  const consent = MethodChannel('org.campusos/consent');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const choice = (provider: 'deepseek', model: 'deepseek-flash', account: null);
  const text = '问\n"答"';
  const receipt = 'one-time-receipt';
  final sent = <MethodCall>[];
  final granted = <MethodCall>[];
  var id = receipt;
  Future<void> emit(Map args) async {
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('delta', args)),
      (_) {},
    );
  }

  Future<void> delta(String text, [String? ticket]) =>
      emit({'id': ticket ?? id, 'text': text});

  setUp(() {
    sent.clear();
    granted.clear();
    id = receipt;
    messenger.setMockMethodCallHandler(consent, (call) async {
      granted.add(call);
      return id;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(consent, null);
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('stream options match one consent and exact native body', () async {
    for (final model in [
      'deepseek-flash',
      'deepseek-v4-flash',
      'deepseek-v4-pro',
    ]) {
      expect(supportsModelStream('deepseek', model), isTrue);
      for (final effort in [null, 'none', 'low', 'high', 'max']) {
        final progress = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          sent.add(call);
          await delta('一');
          await delta('旧回复', 'previous-stream');
          await delta('二');
          return '一二';
        });
        final before = sent.length;
        final stream = (await approveModelStream(
          (provider: 'deepseek', model: model, account: null),
          text,
          effort,
        ))!;
        expect(sent.length, before);
        expect(granted.last.method, 'confirmText');
        final common = {
          'provider': 'deepseek',
          'model': model,
          'account': null,
          'effort': ?effort,
          'stream': true,
        };
        expect(granted.last.arguments, {...common, 'question': text});
        final reply = await stream.start(progress.add);
        expect(reply, (answer: '一二', error: null));
        expect(progress, ['一', '一二']);
        expect(sent.last.method, 'ask');
        expect(sent.last.arguments, {
          ...common,
          'key': id,
          'body': jsonEncode({
            'model': model,
            'messages': [
              {'role': 'user', 'content': text},
            ],
            if (effort == 'none')
              'thinking': {'type': 'disabled'}
            else
              'reasoning_effort': ?effort,
            'stream': true,
          }),
        });
        expect((await stream.start(progress.add)).error, 'denied');
        stream.stop();
        expect(sent.length, before + 1);
      }
    }
  });

  test('invalid options do not prompt, refusal never dispatches', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call);
      return 'answer';
    });
    for (final (provider, model, effort) in [
      ('deepseek', 'other', null),
      ('openai', 'gpt-5.4', 'high'),
      ('openRouter', 'deepseek-flash', null),
      ('deepseek', 'deepseek-flash', 'medium'),
    ]) {
      final stream = await approveModelStream(
        (provider: provider, model: model, account: null),
        text,
        effort,
      );
      expect((await stream!.start((_) {})).error, 'invalid');
    }
    expect(granted, isEmpty);
    messenger.setMockMethodCallHandler(consent, (call) async => null);
    expect(await approveModelStream(choice, text, null), isNull);
    expect(sent, isEmpty);
  });

  test(
    'a receipt split across deltas is never previewed, even on failure',
    () async {
      for (final finish in [true, false]) {
        final seen = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'stop') return null;
          await delta('安全正文${receipt.substring(0, 12)}');
          if (finish) await delta(receipt.substring(12));
          return '安全正文$receipt';
        });
        final s = (await approveModelStream(choice, text, null))!;
        expect((await s.start(seen.add)).answer, isNull);
        expect(seen, ['安全正文']);
      }
    },
  );

  test(
    'a rejected receipt cannot dispatch and a benign prefix is released',
    () async {
      final seen = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        sent.add(call);
        await delta('one-');
        await delta('piece');
        return 'one-piece';
      });
      id = 'invalid receipt';
      final invalid = (await approveModelStream(choice, text, null))!;
      expect((await invalid.start(seen.add)).answer, isNull);
      expect(sent, isEmpty);
      id = receipt;
      final good = (await approveModelStream(choice, text, null))!;
      expect((await good.start(seen.add)).answer, 'one-piece');
      expect(seen, ['one-piece']);
    },
  );

  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['CAMPUS_RUNTIME'];
  test(
    'Android SSE parser to Flutter progress and final response',
    () async {
      // The base already ships the Android transport. Exercise the same
      // readDeepSeek that ModelTransport.cancellable uses on text/event-stream.
      final temp = await Directory.systemTemp.createTemp('campus_stream');
      addTearDown(() => temp.delete(recursive: true));
      final runner = File('${temp.path}/Feed.kt');
      await runner.writeAsString(r'''
package org.campusos.campusos
import org.json.JSONArray
fun main(){
 val deltas=JSONArray()
 val bytes="""data: {"object":"chat.completion.chunk","id":"a","choices":[{"index":0,"delta":{"content":"甲"},"finish_reason":null}]}

data: {"object":"chat.completion.chunk","id":"a","choices":[{"index":0,"delta":{"content":"乙"},"finish_reason":"stop"}]}

data: [DONE]

""".byteInputStream()
 val finalText=readDeepSeek(bytes,"sample-only",{false}){deltas.put(it)}
 print(JSONArray().put(deltas).put(finalText))
}
''');
      final folder = temp.path;
      final compiled = await Process.run('java', [
        '-cp',
        compiler!,
        'org.jetbrains.kotlin.cli.jvm.K2JVMCompiler',
        '-no-stdlib',
        '-no-reflect',
        '-classpath',
        runtime!,
        '-d',
        folder,
        runner.path,
        'android/app/src/main/kotlin/org/campusos/campusos/DeepSeekStream.kt',
      ]);
      expect(compiled.exitCode, 0);
      final native = await Process.run('java', [
        '-Dfile.encoding=UTF-8',
        '-cp',
        folder + (Platform.isWindows ? ';' : ':') + runtime,
        'org.campusos.campusos.FeedKt',
      ], stdoutEncoding: utf8);
      expect(native.exitCode, 0);
      final frames = jsonDecode(native.stdout) as List;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'ask');
        expect(call.arguments['stream'], true);
        for (final piece in frames.first) {
          await delta(piece, call.arguments['key']);
        }
        return frames.last;
      });
      final seen = <String>[];
      final s = (await approveModelStream(choice, text, null))!;
      expect((await s.start(seen.add)).answer, '甲乙');
      expect(seen, ['甲', '甲乙']);
    },
    skip: compiler == null || runtime == null,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('stop before start revokes once and blocks dispatch', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call);
      return null;
    });
    final s = (await approveModelStream(choice, text, null))!;
    s.stop();
    s.stop();
    expect((await s.start((_) {})).error, 'stopped');
    expect(sent.single.method, 'stop');
    expect(sent.single.arguments, id);
  });

  test('stop returns promptly, a late reply cannot cross receipts', () async {
    final late = Completer<String>();
    final first = Completer<void>();
    final startedAgain = Completer<void>();
    final second = Completer<String>();
    final progress = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call);
      if (call.method == 'stop') return null;
      if (call.arguments['key'] == receipt) {
        await delta('旧');
        first.complete();
        return late.future;
      }
      startedAgain.complete();
      return second.future;
    });
    final s = (await approveModelStream(choice, text, null))!;
    final answer = s.start(progress.add);
    await first.future;
    s.stop();
    expect((await answer).error, 'stopped');
    id = 'another-receipt';
    final retry = (await approveModelStream(choice, text, null))!;
    final answer2 = retry.start(progress.add);
    await startedAgain.future;
    await delta('迟到了', receipt);
    s.stop();
    late.complete('旧内容');
    await delta('新');
    second.complete('新');
    expect((await answer2).answer, '新');
    expect(progress, ['旧', '新']);
    expect(sent.map((call) => call.method), ['ask', 'stop', 'ask']);
    expect(sent[1].arguments, receipt);
    expect(granted.length, 2);
  });

  testWidgets('a silent channel times out and cancels only its own id', (
    tester,
  ) async {
    final late = Completer<String>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call);
      if (call.method == 'stop') return null;
      return late.future;
    });
    final stream = (await approveModelStream(choice, text, null))!;
    final answer = stream.start((_) {});
    await tester.pump(const Duration(seconds: 186));
    expect((await answer).error, 'unavailable');
    expect(sent.map((call) => call.method), ['ask', 'stop']);
    expect(sent.last.arguments, id);
    late.complete('late');
    await tester.pump();
  });

  test(
    'out of order, invalid or incomplete data is never a final answer',
    () async {
      for (final mode in [
        'bad',
        'reasoning',
        'receipt',
        'mismatch',
        'failure',
        'paused',
      ]) {
        final visible = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          sent.add(call);
          if (call.method == 'stop') return null;
          switch (mode) {
            case 'bad':
              await emit({'id': id, 'text': 123});
            case 'reasoning':
              await emit({
                'id': id,
                'text': 'x',
                'reasoning_content': 'private',
              });
            case 'receipt':
              await delta(id);
            case 'mismatch':
              await delta('不同');
            case 'failure':
              throw PlatformException(code: 'unavailable');
            case 'paused':
              throw PlatformException(code: 'stopped');
          }
          return 'answer';
        });
        final s = (await approveModelStream(choice, text, 'high'))!;
        final result = await s.start(visible.add);
        expect(result.answer, isNull);
        expect(result.error, mode == 'paused' ? 'stopped' : 'unavailable');
        expect(visible, mode == 'mismatch' ? ['不同'] : isEmpty);
      }
      expect(sent.where((c) => c.method == 'ask').length, 6);
      expect(granted.length, 6);
    },
  );
}
