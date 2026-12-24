import 'data/demo_tasks.dart';
import 'external/demo_tutor.dart';
import 'external/android_host.dart';
import 'external/portal.dart';
import 'monitoring/counters.dart';
import 'services/campus_service.dart';
import 'services/workspace.dart';

StudyService demoStudy({DateTime Function()? clock}) =>
    StudyService(DemoTasks(clock ?? DateTime.now), DemoTutor(), Counters());

AccountService accounts(SessionHost host) =>
    AccountService(PlatformPortal(host), Counters());

AccountService androidAccounts() => accounts(AndroidHost());

Future<String> appearance([String? choice]) => AndroidHost.theme(choice);

Workspace mobileWorkspace() {
  final start = DateTime.now();
  return Workspace(androidAccounts(), demoStudy(clock: () => start));
}
