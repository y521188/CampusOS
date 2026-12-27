import 'external/model_api.dart';
import 'data/demo_tasks.dart';
import 'external/demo_tutor.dart';
import 'external/android_host.dart';
import 'external/portal.dart';
import 'external/work_reader.dart';
import 'monitoring/counters.dart';
import 'services/campus_service.dart';
import 'services/prompt_library.dart';
import 'services/reasoning_options.dart';
import 'services/workspace.dart';

StudyService demoStudy({DateTime Function()? clock}) =>
    StudyService(DemoTasks(clock ?? DateTime.now), DemoTutor(), Counters());

AccountService accounts(SessionHost host) =>
    AccountService(PlatformPortal(host), Counters());

AccountService androidAccounts() => accounts(AndroidHost());

Future<String> appearance([String? choice]) => AndroidHost.theme(choice);

PromptLibrary promptLibrary(ApprovedModelChoice choice) => PromptLibrary(
  (revision, data) => AndroidHost.prompts(
    choice.provider,
    choice.model,
    choice.account,
    revision,
    data,
  ),
);

Workspace mobileWorkspace() {
  final start = DateTime.now();
  final reader = WorkReader();
  return Workspace(androidAccounts(), demoStudy(clock: () => start), (
    read: (campus, ai) async {
      final page = await reader.read(campus, uai: ai);
      return (state: page.state.name, tasks: page.tasks);
    },
    visit: (campus, ai) => reader.visit(campus, uai: ai),
  ));
}

List<String> modelProviders() => Provider.values.map((p) => p.name).toList();

typedef ApprovedModelChoice = ({
  String provider,
  String model,
  String? account,
});
typedef ApprovedModelReply = ({String? answer, String? error});
typedef ApprovedModelStream = ({
  Future<ApprovedModelReply> Function(void Function(String)) start,
  void Function() stop,
});

bool supportsModelStream(String provider, String model) =>
    provider == 'deepseek' &&
    const {
      'deepseek-flash',
      'deepseek-v4-flash',
      'deepseek-v4-pro',
    }.contains(model);

Future<ApprovedModelStream?> approveModelStream(
  ApprovedModelChoice choice,
  String text,
  String? effort,
) async {
  final stream = AndroidModelStream();
  final send = await _prepareModel(choice, text, effort, stream);
  if (send == null) return null;
  var started = false;
  Future<ApprovedModelReply> start(void Function(String) onText) async {
    if (started) return (answer: null, error: 'denied');
    started = true;
    stream.onText = onText;
    final reply = await send();
    return stream.stopped ? (answer: null, error: 'stopped') : reply;
  }

  return (start: start, stop: stream.stop);
}

Future<Future<ApprovedModelReply> Function()?> approveModelText(
  ApprovedModelChoice choice,
  String text,
) => _prepareModel(choice, text, null);

Future<Future<ApprovedModelReply> Function()?> approveModelWithEffort(
  ApprovedModelChoice choice,
  String text,
  String effort,
) => _prepareModel(choice, text, effort);

Future<Future<ApprovedModelReply> Function()?> _prepareModel(
  ApprovedModelChoice choice,
  String text,
  String? effort, [
  AndroidModelStream? stream,
]) async {
  if (!modelProviders().contains(choice.provider) ||
      stream != null && !supportsModelStream(choice.provider, choice.model) ||
      effort != null &&
          !reasoningLevels(choice.provider, choice.model).contains(effort)) {
    return () async => (answer: null, error: 'invalid');
  }
  final api = ModelApi(
    Provider.values.byName(choice.provider),
    choice.model,
    (provider, model, question, account) => AndroidHost.confirmText(
      provider.name,
      model,
      question,
      account,
      effort: effort,
      stream: stream != null,
    ),
    account: choice.account,
    effort: effort,
    stream: stream,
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
