import 'package:campusos/bootstrap.dart';
import 'package:campusos/contracts/campus.dart';
import 'package:campusos/presentation/home.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('platform observations stay separate and do not authorize work', (
    tester,
  ) async {
    final workspace = mobileWorkspace();
    workspace.hints.addAll({
      Campus.chaoxing: SessionHint.observed,
      Campus.unipus: SessionHint.signIn,
      Campus.mooc: SessionHint.unknown,
    });
    await tester.pumpWidget(CampusApp(workspace: workspace));
    await tester.tap(find.text('连接平台'));
    await tester.pumpAndSettle();
    for (final label in ['检测到登录迹象', '需要登录', '未能确认']) {
      expect(find.textContaining(label), findsOneWidget);
    }
    expect(find.text('已登录'), findsNothing);
    expect(workspace.tasks, isEmpty);
  });
}
