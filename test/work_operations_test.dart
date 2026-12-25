import 'dart:async';
import 'dart:convert';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/contracts/campus.dart';
import 'package:campusos/services/workspace.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const portal = MethodChannel('org.campusos/portal');
  final bus = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => bus.setMockMethodCallHandler(portal, null));

  String result(String state) => jsonEncode({
    'state': state,
    'items': [
      if (state == 'page' || state == 'partial')
        {'title': '页面作业', 'course': '教学示例', 'due': null},
    ],
  });

  test(
    'read and revisit stay on one platform edition and use different actions',
    () async {
      final workspace = mobileWorkspace();
      expect(workspace.supportsWork, isTrue);
      final calls = <MethodCall>[];
      bus.setMockMethodCallHandler(portal, (call) async {
        calls.add(call);
        return call.method == 'readPage' ? result('partial') : 'closed';
      });

      final ids = <String>{};
      for (final (campus, ai, host) in [
        (Campus.chaoxing, false, 'mooc1.chaoxing.com'),
        (Campus.unipus, false, 'u.unipus.cn'),
        (Campus.unipus, true, 'uai.unipus.cn'),
        (Campus.mooc, false, 'www.icourse163.org'),
      ]) {
        calls.clear();
        final page = await workspace.readWork(campus, ai);
        expect(page.state, 'partial');
        expect(page.tasks.single.campus, campus);
        expect(ids.add(page.tasks.single.id), isTrue);
        expect(page.tasks.clear, throwsUnsupportedError);
        expect(await workspace.visitWork(campus, ai), isTrue);
        expect(calls.map((c) => c.method), ['readPage', 'open']);
        expect(calls.first.arguments, calls.last.arguments);
        final args = calls.last.arguments as Map;
        final entry = Uri.parse(args['url']);
        expect(entry.scheme, 'https');
        expect(entry.host, host);
        expect(args['domains'], contains(host));
        expect(args['campus'], campus.name);
        expect(
          args.keys,
          unorderedEquals(['campus', 'title', 'url', 'domains']),
        );
        expect(workspace.tasks, isEmpty);
        expect(workspace.current.attachment, isNull);
        expect(workspace.hints, isEmpty);
      }
    },
  );

  test(
    'cancel ignores late data and holds the browser until it returns',
    () async {
      final workspace = mobileWorkspace();
      var calls = 0;
      final pending = Completer<String>();
      bus.setMockMethodCallHandler(portal, (call) async {
        calls++;
        return calls == 1 ? pending.future : result('page');
      });
      final first = workspace.readWork(Campus.mooc, false);
      workspace.cancelWork();
      expect(
        (await workspace.readWork(Campus.mooc, false)).state,
        'unavailable',
      );
      expect(await workspace.visitWork(Campus.unipus, true), isFalse);
      await workspace.connect(Campus.chaoxing);
      expect(calls, 1);
      pending.complete(result('page'));
      final stale = await first;
      expect(stale.tasks, isEmpty);
      expect(stale.state, 'unavailable');
      expect((await workspace.readWork(Campus.unipus, true)).state, 'page');
      expect(calls, 2);
    },
  );

  test(
    'demo entry invalidates the previous read even after leaving demo',
    () async {
      final workspace = mobileWorkspace();
      final pending = Completer<String>();
      var calls = 0;
      bus.setMockMethodCallHandler(portal, (call) {
        calls++;
        return pending.future;
      });
      final waiting = workspace.readWork(Campus.mooc, false);
      await workspace.startDemo();
      expect(workspace.tasks.any((t) => t.title == '页面作业'), isFalse);
      expect((await workspace.readWork(Campus.mooc, false)).tasks, isEmpty);
      expect(await workspace.visitWork(Campus.unipus, false), isFalse);
      workspace.leaveDemo();
      pending.complete(result('page'));
      expect((await waiting).tasks, isEmpty);
      expect(workspace.tasks, isEmpty);
      expect(calls, 1);
    },
  );

  test(
    'login prevents a second browser and unsupported editions never open',
    () async {
      final workspace = mobileWorkspace();
      final pending = Completer<String>();
      var calls = 0;
      bus.setMockMethodCallHandler(portal, (call) {
        calls++;
        return pending.future;
      });
      expect(await workspace.visitWork(Campus.mooc, true), isFalse);
      expect(
        (await workspace.readWork(Campus.chaoxing, true)).state,
        'unavailable',
      );
      expect(calls, 0);
      final login = workspace.connect(Campus.mooc);
      expect(
        (await workspace.readWork(Campus.mooc, false)).state,
        'unavailable',
      );
      pending.complete('closed');
      await login;
      expect(calls, 1);
      expect(workspace.hints[Campus.mooc], SessionHint.unknown);
    },
  );

  test(
    'failures never turn into a successful empty list or trigger retries',
    () async {
      final workspace = mobileWorkspace();
      var calls = 0;
      bus.setMockMethodCallHandler(portal, (call) async {
        calls++;
        return switch (calls) {
          1 => throw PlatformException(code: 'offline'),
          2 => result('login'),
          3 => result('unknown'),
          4 => 'invalid',
          _ => 'unavailable',
        };
      });
      for (final state in ['unavailable', 'login', 'unknown', 'unavailable']) {
        final page = await workspace.readWork(Campus.chaoxing, false);
        expect(page.state, state);
        expect(page.tasks, isEmpty);
      }
      expect(await workspace.visitWork(Campus.chaoxing, false), isFalse);
      expect(calls, 5);
    },
  );

  test(
    'leaving before demo loads cannot restore it or lose a later entry',
    () async {
      final workspace = mobileWorkspace();
      final pending = workspace.startDemo();
      workspace.leaveDemo();
      await pending;
      expect(workspace.preview, isFalse);
      expect(workspace.tasks, isEmpty);
      final previous = workspace.startDemo();
      workspace.leaveDemo();
      final current = workspace.startDemo();
      await Future.wait([previous, current]);
      expect(workspace.preview, isTrue);
      expect(workspace.tasks, isNotEmpty);
    },
  );

  test('a previous browser cannot update hints after changing mode', () async {
    final pending = Completer<String>();
    bus.setMockMethodCallHandler(portal, (call) => pending.future);
    final workspace = mobileWorkspace();
    final login = workspace.connect(Campus.chaoxing);
    await workspace.startDemo();
    workspace.leaveDemo();
    pending.complete('closed');
    await login;
    expect(workspace.hints, isEmpty);
  });

  test('invalid injected tasks cannot move between platforms', () async {
    final workspace = Workspace(androidAccounts(), demoStudy(), (
      read: (_, _) async => (
        state: 'page',
        tasks: [
          (id: '1', title: '其他平台', campus: Campus.mooc, course: '', due: null),
        ],
      ),
      visit: (_, _) async => false,
    ));
    final page = await workspace.readWork(Campus.unipus, true);
    expect(page.state, 'unavailable');
    expect(page.tasks, isEmpty);
  });
}
