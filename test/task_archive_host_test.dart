import 'package:campusos/external/android_host.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'queue operations use a separate namespace, scope and revision',
    () async {
      const channel = MethodChannel('org.campusos/chat-archive');
      final bus =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      bus.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return {'revision': calls.length.toString()};
      });
      addTearDown(() => bus.setMockMethodCallHandler(channel, null));
      const scope = {
        'provider': 'deepseek',
        'model': 'deepseek-flash',
        'account': null,
      };
      final loaded = await AndroidHost.pendingTasks(
        'deepseek',
        'deepseek-flash',
        null,
        null,
        null,
      );
      expect(calls.single.method, 'loadTasks');
      expect(calls.single.arguments, scope);
      final data = Uint8List.fromList([1, 2, 3]);
      await AndroidHost.pendingTasks(
        'deepseek',
        'deepseek-flash',
        null,
        loaded!['revision'] as String,
        data,
      );
      expect(calls.last.method, 'saveTasks');
      expect(calls.last.arguments, {...scope, 'revision': '1', 'data': data});
      await AndroidHost.pendingTasks(
        'deepseek',
        'deepseek-flash',
        'tenant',
        null,
        null,
      );
      expect(calls.last.arguments, {...scope, 'account': 'tenant'});
    },
  );
}
