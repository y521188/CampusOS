import 'package:campusos/bootstrap.dart';
import 'package:campusos/presentation/home.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const updates = MethodChannel('org.campusos/updates');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('about and software updates in $mode', (tester) async {
      final calls = <MethodCall>[];
      final data = <String, Object?>{
        'current': '1.0.0',
        'auto': true,
        'phase': 'idle',
      };
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 760);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(() => messenger.setMockMethodCallHandler(updates, null));
      messenger.setMockMethodCallHandler(updates, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'auto':
            data['auto'] = call.arguments;
          case 'check':
            data['phase'] = 'empty';
          case 'download':
            data.addAll({'phase': 'downloading', 'percent': 42});
          case 'cancel':
            data['phase'] = 'available';
        }
        return data;
      });

      Future<void> push(String phase, [String message = '']) async {
        data.addAll({'phase': phase, 'message': message});
        await messenger.handlePlatformMessage(
          updates.name,
          updates.codec.encodeMethodCall(MethodCall('state', data)),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      Future<void> tap(String text) async {
        await tester.tap(find.text(text).last);
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(
        CampusApp(workspace: mobileWorkspace(), mode: ValueNotifier(mode)),
      );
      await tester.pumpAndSettle();
      expect(calls.single.method, 'resume');
      await tester.tap(find.byTooltip('打开侧栏'));
      await tester.pumpAndSettle();
      await tap('设置');
      await tap('关于');
      expect(find.text('版本 1.0.0'), findsOneWidget);
      await tap('自动下载更新');
      expect(calls.last.arguments, false);
      await tap('软件更新');
      expect(calls.last.method, 'check');
      expect(find.text('暂无正式发布'), findsWidgets);
      await push('idle', 'checkFailed');
      expect(find.textContaining('检查失败'), findsOneWidget);
      await push('latest');
      expect(find.text('已是最新版本'), findsWidgets);
      data.addAll({
        'version': '1.1.0',
        'id': 'new',
        'notes': '修复离线问题',
        'bytes': 1048576,
      });
      await push('available');
      expect(find.text('修复离线问题'), findsOneWidget);
      await tap('立即下载');
      expect(calls.last.arguments, 'new');
      expect(find.textContaining('42%'), findsWidgets);
      await tap('取消下载');
      expect(calls.last.method, 'cancel');
      await push('failed');
      await tap('重新下载');
      expect(calls.last.method, 'download');
      await push('ready');
      expect(calls.any((c) => c.method == 'install'), isFalse);
      await tap('安装更新');
      expect(calls.last.method, 'install');
      expect(calls.last.arguments, 'new');
      await push('ready', 'permission');
      expect(find.textContaining('允许安装'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('安装更新'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    });
  }

  testWidgets('download prompt can be dismissed without installing', (
    tester,
  ) async {
    addTearDown(() => messenger.setMockMethodCallHandler(updates, null));
    final calls = <String>[];
    messenger.setMockMethodCallHandler(updates, (call) async {
      calls.add(call.method);
      return {
        'current': '1.0.0',
        'phase': 'ready',
        'version': '1.1.0',
        'id': 'new',
      };
    });
    await tester.pumpWidget(CampusApp(workspace: mobileWorkspace()));
    await tester.pumpAndSettle();
    expect(find.text('CampusOS 1.1.0 已下载'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('安装'), findsNothing);
    expect(calls, ['resume']);
  });
}
