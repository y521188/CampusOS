import 'dart:convert';

import 'package:campusos/presentation/design.dart';
import 'package:campusos/presentation/period_settings.dart';
import 'package:campusos/presentation/timetable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String? saved;
  late int mondayMs;
  final lesson = [
    '物理',
    '林老师',
    'A101',
    2,
    1,
    2,
    [1],
    0,
  ];

  Future<void> launch(WidgetTester t, [List? plan]) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 780);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    mondayMs = monday(DateTime.now()).millisecondsSinceEpoch;
    saved = jsonEncode([
      mondayMs,
      [lesson],
      ?plan,
    ]);
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(bridge, (call) async {
      if (call.method == 'load') return saved;
      if (call.method == 'save') {
        saved = call.arguments;
        return true;
      }
      if (call.method == 'excel') {
        return [
          columns,
          ['体育', '', '操场', '7', '7', '8', '1', '4', '全周'],
        ];
      }
      throw StateError(call.method);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
    await t.pumpWidget(
      StyleScope(
        notifier: ValueNotifier(CampusStyle.simple),
        child: const MaterialApp(home: Timetable()),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.tap(finder.last);
    await t.pumpAndSettle();
  }

  final settings = find.byTooltip('作息设置');
  final save = find.text('保存');
  final fields = find.byType(TextField);
  int rows(WidgetTester t) => t.widget<Table>(find.byType(Table)).children.length;

  testWidgets('legacy data, partial times, visibility and reopening', (t) async {
    await launch(t);
    expect(rows(t), 20);
    await tap(t, settings);
    expect(t.widget<DropdownButton<int>>(find.byType(DropdownButton<int>)).items!.first.value, 2);
    await tap(t, find.byType(Switch));
    await t.enterText(fields.at(0), '0800');
    expect(t.widget<TextField>(fields.first).controller!.text, '08:00');
    await t.enterText(fields.at(1), '0845');
    await tap(t, save);
    expect(find.text('08:00\n08:45'), findsOneWidget);
    expect(jsonDecode(saved!)[1], [lesson]);
    await tap(t, settings);
    await tap(t, find.byType(Switch));
    await tap(t, save);
    expect(find.text('08:00\n08:45'), findsNothing);
    expect(PeriodPlan.read(jsonDecode(saved!)[2]).times[1], (480, 525));
    await tap(t, settings);
    expect(t.widget<TextField>(fields.first).controller!.text, '08:00');
    await t.enterText(fields.first, '0900');
    await t.pageBack();
    await t.pumpAndSettle();
    expect(PeriodPlan.read(jsonDecode(saved!)[2]).times[1], (480, 525));
  });

  testWidgets('changing count, import preview and two-slot height', (t) async {
    await launch(t, [
      4,
      true,
      [1, 480, 525],
      [4, 670, 715],
    ]);
    await tap(t, settings);
    await tap(t, find.byType(DropdownButton<int>));
    await t.drag(find.text('6 节').last, const Offset(0, 180));
    await t.pumpAndSettle();
    await tap(t, find.text('2 节'));
    await tap(t, save);
    expect(rows(t), 2);
    expect(find.text('11:10\n11:55'), findsNothing);
    await tap(t, find.byIcon(Icons.add));
    await tap(t, find.text('Excel 导入'));
    expect(find.textContaining('增加到 8 节'), findsOneWidget);
    await tap(t, find.text('确认加入'));
    expect(rows(t), 8);
    expect(find.text('11:10\n11:55'), findsOneWidget);
    final card = find.ancestor(of: find.text('体育'), matching: find.byType(InkWell));
    expect(t.getSize(card).height, 124);
    expect(PeriodPlan.read(jsonDecode(saved!)[2]).count, 8);
  });

  testWidgets('invalid, incomplete and overlapping times cannot be saved', (t) async {
    await launch(t, [
      8,
      false,
      [1, 480, 525],
    ]);
    final original = saved;
    await tap(t, settings);
    for (final pair in [('2500', '2600'), ('0845', ''), ('0845', '0845'), ('0844', '0930')]) {
      await t.enterText(fields.at(2), pair.$1);
      await t.enterText(fields.at(3), pair.$2);
      await tap(t, save);
      expect(find.textContaining('第 2 节'), findsWidgets);
      expect(saved, original);
    }
    await t.enterText(fields.at(2), '8:45');
    await tap(t, save);
    expect(PeriodPlan.read(jsonDecode(saved!)[2]).times[2], (525, 570));
  });
}
