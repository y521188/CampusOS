import 'dart:async';

import 'package:campusos/presentation/web_research.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('org.campusos/public-web');
  const row = {
    'url': 'https://example.org/path',
    'title': '勾股定理',
    'text': '直角三角形 https://example.org/private',
  };
  final calls = <MethodCall>[];
  String? output;
  Future<void> open(
    WidgetTester t,
    Future<dynamic> Function(MethodCall) handle, {
    bool page = false,
  }) async {
    calls.clear();
    output = null;
    final bus = t.binding.defaultBinaryMessenger;
    bus.setMockMethodCallHandler(channel, (call) {
      calls.add(call);
      return handle(call);
    });
    addTearDown(() => bus.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () async {
                output = await webResearch(
                  c,
                  query: page ? null : '三角形',
                  url: page ? row['url'] : null,
                );
              },
              child: const Text('研究'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('研究'));
    await t.pumpAndSettle();
    expect(calls, isEmpty);
  }

  Future<void> press(WidgetTester t, String label) async {
    await t.ensureVisible(find.text(label));
    await t.tap(find.text(label));
    await t.pumpAndSettle();
  }

  testWidgets(
    'search proposal waits for user then allows review of attributed excerpt',
    (t) async {
      await open(t, (_) async => [row]);
      await press(t, '核对并搜索');
      expect(calls.single.arguments['mode'], 'duck');
      expect(calls.single.arguments['input'], '三角形');
      expect(find.text(row['url']!), findsOneWidget);
      await press(t, '摘录摘要');
      await press(t, '核对摘录（1）');
      expect(output, isNull);
      await press(t, '使用摘录');
      expect(output, contains('勾股定理'));
      expect(output, contains('example.org'));
      expect(output, isNot(contains('https://')));
      expect(calls.length, 1);
    },
  );

  testWidgets('open page and cancel review leaves draft alone', (t) async {
    await open(t, (_) async => [row], page: true);
    await press(t, '核对并读取');
    expect(calls.single.arguments['mode'], 'read');
    await press(t, '查看正文并摘录');
    await t.pageBack();
    await t.pumpAndSettle();
    await t.pageBack();
    await t.pumpAndSettle();
    expect(output, isNull);
  });

  testWidgets('late responses do not restore cancelled sources', (t) async {
    final reply = Completer<dynamic>();
    await open(
      t,
      (call) async => call.method == 'cancel' ? null : reply.future,
    );
    await t.tap(find.text('核对并搜索'));
    await t.pump();
    await press(t, '取消请求');
    expect(calls.last.arguments['id'], calls.first.arguments['id']);
    expect(calls.last.method, 'cancel');
    reply.complete([row]);
    await t.pumpAndSettle();
    expect(find.text('勾股定理'), findsNothing);
  });

  testWidgets('rate limits never switch engines silently', (t) async {
    await open(t, (_) async => throw PlatformException(code: 'limited'));
    await press(t, '核对并搜索');
    expect(calls.length, 1);
    expect(find.textContaining('限流'), findsOneWidget);
  });
}
