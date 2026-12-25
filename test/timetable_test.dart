import 'dart:convert';

import 'package:campusos/presentation/design.dart';
import 'package:campusos/presentation/timetable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final row = ['数学', '张老师', 'A', '1', '1', '2', '1', '16', '单周'];
  test('Excel ranges and parity', () {
    final a = spreadsheet([columns, row]).single;
    expect(a.weeks, {1, 3, 5, 7, 9, 11, 13, 15});
    expect(a.clashes(Course.input([...row.take(8), '双周'], 0)), isFalse);
    expect(a.clashes(Course.row(a.data)), isTrue);
    expect(() => spreadsheet([row, row]), throwsFormatException);
    for (final i in [3, 4, 5, 6, 7]) {
      final bad = [...row]..[i] = '0';
      expect(() => spreadsheet([columns, bad]), throwsFormatException);
    }
  });

  testWidgets('preview and refresh', (t) async {
    String? saved;
    final first = monday(DateTime.now()).millisecondsSinceEpoch;
    final m = t.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(bridge, (call) async {
      switch (call.method) {
        case 'load':
          return saved;
        case 'excel':
          return [columns, row, row];
        case 'save':
          saved = call.arguments;
          return true;
        case 'chaoxing':
          return jsonEncode([
            first,
            [
              for (int w in [1, 2]) ['英语', '', 'B', 2, 1, 2, w],
            ],
          ]);
      }
      throw StateError(call.method);
    });
    addTearDown(() => m.setMockMethodCallHandler(bridge, null));
    await t.pumpWidget(
      StyleScope(
        notifier: ValueNotifier(CampusStyle.glass),
        child: const MaterialApp(home: Timetable()),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f.last);
      await t.tap(f.last);
      await t.pumpAndSettle();
    }

    await tap(find.text('Excel 导入'));
    await tap(find.text('取消'));
    expect(saved, isNull);
    await tap(find.text('Excel 导入'));
    await tap(find.text('确认加入'));
    expect(jsonDecode(saved!)[1], hasLength(1));
    expect(find.textContaining(RegExp('^周[六日]')), findsNWidgets(2));
    final card = find.ancestor(of: find.text('数学'), matching: find.byType(InkWell));
    expect(t.getSize(card).height, 108);
    expect(t.widget<Table>(find.byType(Table)).children.length, 20);
    await tap(find.byIcon(Icons.add));
    await tap(find.text('手动添加'));
    await t.enterText(find.byType(TextFormField).first, '体育');
    await tap(find.text('预览'));
    await tap(find.text('确认加入'));
    for (int i = 0; i < 2; i++) {
      await tap(find.byIcon(Icons.add));
      await tap(find.text('从学习通读取'));
      await tap(find.text('确认加入'));
      final list = jsonDecode(saved!)[1];
      expect(list, hasLength(3));
      expect(list[2][6], [1, 2]);
    }
    await tap(find.byIcon(Icons.chevron_right).first);
    expect(find.text('数学'), findsNothing);
    expect(find.text('体育'), findsOneWidget);
  });
}
