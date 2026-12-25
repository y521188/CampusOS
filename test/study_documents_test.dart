import 'dart:async';

import 'package:campusos/presentation/study_documents.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('org.campusos/documents');
  String? picked;
  Future<void> open(
    WidgetTester t,
    Future<Object?> Function(MethodCall) handler,
  ) async {
    picked = null;
    final bus = t.binding.defaultBinaryMessenger;
    bus.setMockMethodCallHandler(channel, handler);
    addTearDown(() => bus.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () async {
                picked = await pickStudyDocument(c);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets(
    'navigates pages and only returns an edited excerpt on confirmation',
    (t) async {
      final calls = <String>[];
      await open(t, (call) async {
        calls.add(call.method);
        if (call.method == 'close') return null;
        final index = call.arguments['index'] ?? 0;
        return {
          'kind': 'PDF',
          'count': 2,
          'text': index == 0 ? '第一页' : '第二页',
          'ocr': true,
        };
      });
      await t.pumpAndSettle();
      final field = find.byType(TextField);
      await t.enterText(field, '已修改的文字');
      await tap(t, find.byTooltip('下一页'));
      expect(find.text('第二页'), findsOneWidget);
      await tap(t, find.byTooltip('上一页'));
      expect(find.text('已修改的文字'), findsOneWidget);
      t.widget<TextField>(field).controller!.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 3,
      );
      await t.pump();
      expect(picked, isNull);
      await tap(t, find.text('使用摘录 · 3 字'));
      expect(picked, '已修改');
      expect(calls, ['open', 'page', 'page', 'close']);
    },
  );
  testWidgets('rejects excessive size, allows retry and cancellation', (
    t,
  ) async {
    var calls = 0;
    await open(t, (call) async {
      if (calls++ == 0) throw PlatformException(code: 'large');
      return null;
    });
    await t.pumpAndSettle();
    expect(find.textContaining('12 MB'), findsOneWidget);
    await tap(t, find.text('重新选择文档'));
    expect(find.text('open'), findsOneWidget);
    expect(picked, isNull);
  });
  testWidgets('dismissal cancels pending read and discards late content', (
    t,
  ) async {
    final response = Completer<Object?>();
    int? cancelled;
    await open(t, (call) async {
      if (call.method == 'open') return response.future;
      cancelled = call.arguments['id'];
      return null;
    });
    await t.pageBack();
    await t.pumpAndSettle();
    response.complete({'kind': 'TXT', 'count': 1, 'text': '迟到'});
    await t.pumpAndSettle();
    expect(cancelled, isNotNull);
    expect(picked, isNull);
    expect(find.text('迟到'), findsNothing);
  });
}
