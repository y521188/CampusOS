import 'external/model_api.dart';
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

List<String> modelProviders() => Provider.values.map((p) => p.name).toList();

typedef ApprovedModelChoice = ({
  String provider,
  String model,
  String? account,
});
typedef ApprovedModelReply = ({String? answer, String? error});

Future<Future<ApprovedModelReply> Function()?> approveModelText(
  ApprovedModelChoice choice,
  String text,
) async {
  if (!modelProviders().contains(choice.provider)) {
    return () async => (answer: null, error: 'invalid');
  }
  final api = ModelApi(
    Provider.values.byName(choice.provider),
    choice.model,
    (provider, model, question, account) =>
        AndroidHost.confirmText(provider.name, model, question, account),
    account: choice.account,
  );
  try {
    final send = await api.prepare(text);
    return () async {
      try {
        return (answer: await send(), error: null);
      } on ApiFailure catch (error) {
        return (answer: null, error: error.name);
      }
    };
  } on ApiFailure catch (error) {
    if (error == ApiFailure.denied) return null;
    return () async => (answer: null, error: error.name);
  }
}
