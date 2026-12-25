import 'dart:convert';

import 'package:campusos/presentation/cx_shelf.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'manual import, dates, search, account replacement, cancellation',
    (t) async {
      const channel = MethodChannel('org.campusos/portal');
      final bus = t.binding.defaultBinaryMessenger;
      var calls = 0;
      bus.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'cx');
        calls++;
        if (calls == 3) return null;
        return jsonEncode({
          'scope': (calls == 1 ? 'a' : 'b') * 36,
          'kind': 'catalog',
          'partial': true,
          'courses': ['数学'],
          'tasks': [
            if (calls == 1)
              {
                'title': '较晚',
                'course': '数学',
                'due': [2027, 1, 1, 0, 0, 0],
              },
            {
              'title': '较早',
              'course': '英语',
              'due': [2026, 12, 25, 8, 0, 0],
            },
          ],
        });
      });
      addTearDown(() => bus.setMockMethodCallHandler(channel, null));
      await t.pumpWidget(
        MaterialApp(
          home: CxShelf(openSheet: (_, s) async {}, navigate: (_) async {}),
        ),
      );
      expect(calls, 0);
      Future<void> read() async {
        await t.tap(find.text('读取待办'));
        await t.pumpAndSettle();
      }

      await read();
      expect(
        t.getTopLeft(find.text('较早')).dy,
        lessThan(t.getTopLeft(find.text('较晚')).dy),
      );
      await t.enterText(find.byType(TextField), '英语');
      await t.pumpAndSettle();
      expect(find.text('较晚'), findsNothing);
      await t.enterText(find.byType(TextField), '');
      await t.pumpAndSettle();
      await read();
      expect(find.text('较晚'), findsNothing);
      await read();
      expect(find.text('较早'), findsNothing);
    },
  );
}
