import 'dart:async';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/presentation/home.dart';
import 'package:campusos/presentation/model_chat.dart';
import 'package:campusos/services/prompt_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_threads_test.dart' show first, second, button;
import 'widget_test.dart' show tap;

void main() {
  late ModelSession session;
  late Map<Object?, Object?> store;
  var writes = 0;
  Completer<void>? wait;
  final field = find.byType(TextField);
  Future<void> show(WidgetTester t) async {
    await button(t, '添加资料或工具');
    await t.ensureVisible(find.text('常用指令'));
    await t.pumpAndSettle();
    await tap(t, '常用指令');
  }

  Future<void> start(WidgetTester t, {String draft = '原稿'}) async {
    writes = 0;
    wait = null;
    store = {'revision': ''};
    session = ModelSession(['deepseek'], (_, _) => fail('request'))
      ..selected = first;
    final lib = PromptLibrary((revision, data) async {
      await wait?.future;
      if (data == null) return store;
      expect(revision, store['revision']);
      store = {
        'revision': (++writes).toString().padLeft(64, '0'),
        'data': data,
      };
      return {'revision': store['revision']};
    });
    await t.pumpWidget(
      ModelScope(
        session: session,
        prompts: (target) {
          expect(target, first);
          return lib;
        },
        child: CampusApp(workspace: mobileWorkspace()),
      ),
    );
    await tap(t, '模型对话');
    await t.enterText(field, draft);
    await show(t);
    await tap(t, '新建指令');
    await t.enterText(field.first, '整理');
    await t.enterText(field.last, '先总结，再给建议。');
    await tap(t, '保存到本机');
    expect(writes, 1);
  }

  testWidgets('search and preview before appending, no dispatch', (t) async {
    await start(t);
    await t.enterText(field, '/未找到');
    await t.pumpAndSettle();
    expect(find.text('没有匹配的指令'), findsOneWidget);
    await t.enterText(field, '/建议');
    await t.pumpAndSettle();
    await tap(t, '/整理');
    await tap(t, '加入草稿');
    expect(t.widget<TextField>(field).controller!.text, '原稿\n\n先总结，再给建议。\n');
    expect(writes, 1);
  });

  testWidgets('edit, private input, explicit removal and cancellation', (
    t,
  ) async {
    await start(t);
    await tap(t, '/整理');
    await tap(t, '编辑指令');
    await t.enterText(field.last, 'https://example.org');
    await tap(t, '保存到本机');
    expect(writes, 1);
    await t.enterText(field.first, '对比');
    await t.enterText(field.last, '用表格展示利弊。');
    await tap(t, '保存到本机');
    await tap(t, '/对比');
    await tap(t, '删除指令');
    await tap(t, '取消');
    expect(writes, 2);
    await tap(t, '删除指令');
    await tap(t, '确认删除');
    expect(writes, 3);
    expect(find.text('/对比'), findsNothing);
  });

  testWidgets('model round trip invalidates an in-flight read', (t) async {
    await start(t);
    await tap(t, '/整理');
    wait = Completer<void>();
    await t.tap(find.text('加入草稿'));
    await t.pump();
    session.selected = second;
    session.selected = first;
    wait!.complete();
    await t.pumpAndSettle();
    expect(find.textContaining('已关闭'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('原稿'), findsOneWidget);
  });

  testWidgets('changed data cannot be inserted', (t) async {
    await start(t);
    await tap(t, '/整理');
    store = {'revision': ''};
    await tap(t, '加入草稿');
    await tap(t, '重新读取');
    expect(find.text('/整理'), findsNothing);
  });

  testWidgets('never truncate the existing draft or prompt', (t) async {
    await start(t, draft: '问' * 7999);
    await tap(t, '/整理');
    expect(find.textContaining('超过 8000'), findsOneWidget);
    await tap(t, '加入草稿');
    expect(find.text('预览指令'), findsOneWidget);
  });
}
