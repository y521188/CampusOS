import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/presentation/cx_navigation.dart';

void main() {
  testWidgets('no arbitrary app or web text in navigation request', (t) async {
    const channel = MethodChannel('org.campusos/phone');
    final bus = t.binding.defaultBinaryMessenger;
    var installed = false, starts = 0, stops = 0;
    var status = 'busy';
    var delayed = false;
    final pendingApps = Completer<Map<String, String>>();
    final pendingStop = Completer<bool>();
    bus.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'status') return status;
      if (call.method == 'stop') {
        status = 'ready';
        stops++;
        if (delayed) return pendingStop.future;
        return true;
      }
      if (call.method == 'apps' && delayed) return pendingApps.future;
      if (call.method == 'apps') {
        return {
          'other.app': '学习通',
          if (installed) 'com.chaoxing.mobile': '学习通',
        };
      }
      expect(call.method, 'start');
      expect(call.arguments['apps'], ['com.chaoxing.mobile']);
      expect(call.arguments['question'], contains('「待办」'));
      starts++;
      return 'cancel';
    });
    addTearDown(() => bus.setMockMethodCallHandler(channel, null));
    final session = ModelSession(['qwen'], (_, s) async => null)
      ..selected = (provider: 'qwen', model: 'demo', account: null);
    await t.pumpWidget(
      ModelScope(
        session: session,
        child: MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () => cxNavigate(c),
              child: const Text('进入'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String s) async {
      await t.tap(find.text(s));
      await t.pumpAndSettle();
    }

    await tap('进入');
    expect(find.text('手机任务进行中'), findsOneWidget);
    expect(find.text('核对应用与授权'), findsNothing);
    await tap('停止手机任务');
    expect(stops, 1);
    expect(starts, 0);
    expect(find.text('无障碍服务已连接'), findsOneWidget);
    await tap('待办');
    await tap('核对应用与授权');
    expect(starts, 0);
    installed = true;
    await tap('核对应用与授权');
    expect(starts, 1);
    expect(find.text('已取消授权。'), findsOneWidget);
    delayed = true;
    await tap('核对应用与授权');
    await tap('停止手机任务');
    expect(stops, 2);
    pendingApps.complete({'com.chaoxing.mobile': '学习通'});
    await t.pumpAndSettle();
    expect(starts, 1);
    pendingStop.complete(true);
    await t.pumpAndSettle();
    expect(starts, 1);
    expect(find.text('核对应用与授权'), findsOneWidget);
  });
}
