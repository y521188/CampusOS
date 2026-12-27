import 'dart:async';

import 'external/model_api.dart';
import 'services/agent_run.dart';
import 'services/parallel_run.dart';
import 'data/demo_tasks.dart';
import 'external/demo_tutor.dart';
import 'external/android_host.dart';
import 'external/portal.dart';
import 'external/work_reader.dart';
import 'monitoring/counters.dart';
import 'services/campus_service.dart';
import 'services/prompt_library.dart';
import 'services/reasoning_options.dart';
import 'services/task_queue.dart';
import 'services/workspace.dart';

StudyService demoStudy({DateTime Function()? clock}) =>
    StudyService(DemoTasks(clock ?? DateTime.now), DemoTutor(), Counters());

TaskQueue pendingTasks(ApprovedModelChoice choice, Map<String, String> tools) =>
    TaskQueue(
      (revision, bytes) => AndroidHost.pendingTasks(
        choice.provider,
        choice.model,
        choice.account,
        revision,
        bytes,
      ),
      tools,
    );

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

/// Native code independently validates the model, fields and one-use receipt
/// and builds the body from the confirmed text. There is no fallback sender.
Future<WorkerPermit?> approveWorker(
  ApprovedModelChoice choice,
  String text,
  String? effort,
) async {
  if (!modelProviders().contains(choice.provider) ||
      !WorkerRequest.safeText(text) ||
      effort != null &&
          !reasoningLevels(choice.provider, choice.model).contains(effort)) {
    throw const FormatException();
  }
  final fields = Map<String, String?>.unmodifiable({
    'provider': choice.provider,
    'model': choice.model,
    'account': choice.account,
    'question': text,
    'effort': ?effort,
  });
  final id = await AndroidHost.confirmWorker(fields);
  if (id == null) return null;
  if (!RegExp(r'^[a-zA-Z0-9_-]{8,128}$').hasMatch(id) ||
      fields.values.any((v) => v?.contains(id) ?? false)) {
    throw const FormatException();
  }
  var stopped = false, used = false, finished = false;
  void stop() {
    if (stopped || finished) return;
    stopped = true;
    unawaited(AndroidHost.stopWorker(id));
  }

  Future<String?> send() async {
    if (used || stopped) return null;
    used = true;
    try {
      final text = await AndroidHost.askWorker({...fields, 'key': id});
      if (stopped ||
          text == null ||
          text.contains(id) ||
          text.trim().isEmpty ||
          text.length > 16000) {
        return null;
      }
      return text;
    } catch (_) {
      stop();
      return null;
    } finally {
      finished = true;
    }
  }

  return (send: send, stop: stop);
}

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

/// Tool turns with thinking enabled can require replaying private reasoning.
/// Enable only explicit opt-out on verified provider/model pairs.
bool supportsAgentTools(String provider, String model, String? effort) =>
    effort == 'none' &&
    nativeToolModels[provider]?.contains(model) == true &&
    reasoningLevels(provider, model).contains(effort);

Future<AgentOperation?> approveAgentTools(
  ApprovedModelChoice choice,
  AgentPlan plan,
  String? effort,
) async {
  if (choice.account != null ||
      !supportsAgentTools(choice.provider, choice.model, effort)) {
    return null;
  }
  final enabled = plan.tools.toSet();
  const known = {'ask', 'calculate', 'document', 'read_page', 'search'};
  if (enabled.isEmpty ||
      enabled.length != plan.tools.length ||
      !known.containsAll(enabled) ||
      enabled.contains('search') != enabled.contains('read_page') ||
      plan.calls.any((entry) => !enabled.contains(entry.tool)) ||
      plan.calls.length > AgentRun.maxSteps ||
      plan.calls.length == AgentRun.maxSteps && !plan.finalOnly ||
      plan.revisions.length > AgentRun.maxRevisions ||
      plan.revisions.any((s) => !AgentRun.validRevisionText(s)) ||
      plan.goal.isEmpty ||
      plan.goal.length > 1800) {
    throw const FormatException();
  }
  // Capture a flat snapshot before the first await. Native code validates
  // and reconstructs the request and verifies the same fields after approval.
  final fields = <String, String>{
    'provider': choice.provider,
    'model': choice.model,
    'effort': effort!,
    'allowed': (enabled.toList()..sort()).join(','),
    'question': plan.goal,
    'mode': plan.finalOnly ? 'agentFinal' : 'agent',
    'feedback': ?plan.feedback,
    for (final (i, text) in plan.revisions.indexed) 'revision$i': text,
    for (final (i, call) in plan.calls.indexed) ...{
      'id$i': call.id,
      'name$i': call.tool,
      'value$i': call.argument,
      'result$i': call.result,
    },
  };
  final snapshot = Map<String, String>.unmodifiable(fields);
  final receipt = await AndroidHost.confirmAgent(snapshot);
  if (receipt == null) return null;
  if (!RegExp(r'^[a-zA-Z0-9_-]{8,128}$').hasMatch(receipt) ||
      fields.values.any((s) => s.contains(receipt))) {
    throw const FormatException();
  }
  var spent = false, cancelled = false, finished = false;
  void cancel() {
    if (finished || cancelled) return;
    cancelled = true;
    unawaited(AndroidHost.stopAgent(receipt));
  }

  plan.onCancel(cancel);
  if (cancelled) return null;
  return () async {
    if (spent || cancelled) return null;
    spent = true;
    final Map<String, String>? reply;
    try {
      reply = await AndroidHost.approvedAgentPost({
        ...snapshot,
        'key': receipt,
      });
    } on TimeoutException {
      cancel();
      rethrow;
    } finally {
      finished = true;
    }
    if (cancelled || reply == null) return null;
    if (reply.values.any((v) => v.contains(receipt))) {
      throw const FormatException();
    }
    if (reply.length == 1 && reply.containsKey('answer')) {
      return (answer: reply['answer'], id: null, tool: null, argument: null);
    }
    if (!enabled.contains(reply['name']) ||
        plan.finalOnly ||
        reply.length != 3 ||
        reply['id'] == null ||
        reply['name'] == null ||
        reply['value'] == null) {
      throw const FormatException();
    }
    return (
      answer: null,
      id: reply['id'],
      tool: reply['name'],
      argument: reply['value'],
    );
  };
}
