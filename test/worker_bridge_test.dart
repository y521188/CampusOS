import 'dart:async';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/services/parallel_run.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bus = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const consent = MethodChannel('org.campusos/consent');
  const transport = MethodChannel('org.campusos/approved_model');
  const choice = (provider: 'deepseek', model: 'deepseek-flash', account: null);
  final calls = <MethodCall>[];
  final events = <Completer<String>>[];

  setUp(() {
    calls.clear();
    events.clear();
    bus.setMockMethodCallHandler(consent, (call) async {
      calls.add(call);
      return 'fixture-${calls.length}';
    });
    bus.setMockMethodCallHandler(transport, (call) async {
      calls.add(call);
      if (call.method == 'stopWorker') return null;
      events.add(Completer());
      return events.last.future;
    });
  });
  tearDown(() {
    bus.setMockMethodCallHandler(consent, null);
    bus.setMockMethodCallHandler(transport, null);
  });

  test(
    'only exact worker fields and a unique grant cross the channel',
    () async {
      final group = ParallelRun('旅行建议', ['费用', '天气', '出行'], () => true, () {});
      await group.start((s) => approveWorker(choice, s, 'high'));
      expect(events, hasLength(3));
      for (int i = 0; i < 3; i++) {
        final approval = calls[i * 2];
        expect(approval.method, 'confirmWorker');
        expect(approval.arguments['question'], contains(group.tasks[i]));
        expect(approval.arguments, {
          'question': approval.arguments['question'],
          'provider': 'deepseek',
          'account': null,
          'model': 'deepseek-flash',
          'effort': 'high',
        });
        final sent = calls[i * 2 + 1];
        expect(sent.method, 'askWorker');
        expect(sent.arguments, {
          ...approval.arguments as Map,
          'key': 'fixture-${2 * i + 1}',
        });
      }
      group.stop(1);
      expect(calls.last.method, 'stopWorker');
      expect(calls.last.arguments, 'fixture-3');
      events[1].complete('已停止');
      events[0].complete('42元');
      events[2].complete('地铁');
      await Future<void>.delayed(Duration.zero);
      expect(group.answer(1), isNull);
      expect(group.answer(0), '42元');
      expect(group.answer(2), '地铁');
      group.close();
      expect(calls, hasLength(7));
    },
  );
  test('stopping before use and after dispatch refuses stale work', () async {
    final first = (await approveWorker(choice, '问题一', null))!;
    first.stop();
    first.stop();
    expect(await first.send(), isNull);
    expect(calls, hasLength(2));
    final second = (await approveWorker(choice, '问题二', null))!;
    final late = second.send();
    expect(await second.send(), isNull);
    second.stop();
    events.last.complete('旧回复');
    expect(await late, isNull);
    expect(calls, hasLength(5));
  });

  test('invalid settings or private input do not start approval', () async {
    await expectLater(
      approveWorker(choice, '问题', 'bad'),
      throwsFormatException,
    );
    await expectLater(
      approveWorker(choice, '验证码：示例', null),
      throwsFormatException,
    );
    expect(calls, isEmpty);
  });
  test('no dispatch on declined approval and no receipt echo', () async {
    final value = (await approveWorker(choice, '问题', null))!;
    final dispatched = value.send();
    events.last.complete('fixture-1');
    expect(await dispatched, isNull);
    bus.setMockMethodCallHandler(consent, (call) async => null);
    expect(await approveWorker(choice, '问题', null), isNull);
    expect(calls, hasLength(2));
  });
}
