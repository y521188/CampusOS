import 'dart:async';

import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/presentation/reply_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show open, button, first, second;
import 'widget_test.dart' show tap;

void main() {
  final field = find.byType(TextField);
  final requests = <String>[];
  const raw = '**原文**\n第二行';
  Future<ModelSession> ready(WidgetTester t) async {
    requests.clear();
    final s = ModelSession(['deepseek'], (_, q) async {
      requests.add(q);
      return () async => (answer: raw, error: null);
    });
    await open(t, s);
    await t.enterText(field, '原问题');
    await button(t, '核对发送');
    return s;
  }

  String draft(WidgetTester t) =>
      t.widget<TextField>(field.first).controller!.text;

  testWidgets('quote a section without overwriting draft or sending', (
    t,
  ) async {
    await ready(t);
    await t.enterText(field, '请核对');
    await button(t, '引用回答');
    expect(t.widget<TextField>(field.last).controller!.text, raw);
    await t.enterText(field.last, 'a\r\nb\u2028c');
    await tap(t, '追加到草稿');
    expect(draft(t), '请核对\n\n> 引用之前的回答\n> a\n> b\n> c\n\n');
    expect(requests, ['原问题']);
    await button(t, '新对话');
    expect(find.byType(ReplyActions), findsNothing);
    await button(t, '历史对话');
    await tap(t, '原问题');
    expect(draft(t), startsWith('请核对'));
  });
  testWidgets('edit a copy, cancel and explicitly resend', (t) async {
    await ready(t);
    await button(t, '重新编辑问题');
    await t.enterText(field.last, '改动');
    await tap(t, '取消');
    expect(draft(t), '');
    await button(t, '重新编辑问题');
    expect(t.widget<TextField>(field.last).controller!.text, '原问题');
    await t.enterText(field.last, '换个角度');
    await tap(t, '放入草稿');
    expect(requests, ['原问题']);
    expect(find.text('原问题'), findsOneWidget);
    await button(t, '核对发送');
    expect(requests, ['原问题', '换个角度']);
  });
  testWidgets('do not apply a stale model epoch or overlong quote', (t) async {
    final s = await ready(t);
    await t.enterText(field, 'x' * 7990);
    await button(t, '引用回答');
    expect(
      t
          .widget<FilledButton>(find.widgetWithText(FilledButton, '追加到草稿'))
          .onPressed,
      isNull,
    );
    await tap(t, '取消');
    await t.enterText(field, '保留');
    await button(t, '重新编辑问题');
    s.selected = second;
    s.selected = first;
    await tap(t, '追加到草稿');
    expect(draft(t), '保留');
    expect(requests, hasLength(1));
  });
  testWidgets('clipboard only on click, copy verbatim source', (t) async {
    final written = <String>[];
    final mock = t.binding.defaultBinaryMessenger.setMockMethodCallHandler;
    mock(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        written.add(call.arguments['text'] as String);
      }
      return null;
    });
    addTearDown(() => mock(SystemChannels.platform, null));
    await ready(t);
    expect(written, isEmpty);
    await button(t, '复制回答原文');
    expect(written, [raw]);
    expect(requests, hasLength(1));
  });
  testWidgets('no turn actions while waiting on a model operation', (t) async {
    final grant = Completer<ApprovedSend?>();
    var calls = 0;
    await open(
      t,
      ModelSession(['deepseek'], (_, q) async {
        if (calls++ == 0) return () async => (answer: raw, error: null);
        return grant.future;
      }),
    );
    await t.enterText(field, '原问题');
    await button(t, '核对发送');
    expect(find.byType(ReplyActions), findsOneWidget);
    await t.enterText(field, '第二轮');
    await t.tap(find.byTooltip('核对发送'));
    await t.pump();
    expect(find.byType(ReplyActions), findsNothing);
    grant.complete(null);
    await t.pumpAndSettle();
    expect(find.byType(ReplyActions), findsOneWidget);
  });
}
