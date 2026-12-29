import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../services/agent_run.dart';
import '../services/parallel_run.dart';
import '../services/evidence_check.dart';
import '../services/prompt_library.dart';
import '../services/study_context.dart';
import '../services/task_queue.dart';
import 'agent_card.dart';
import 'answer_body.dart';
import 'chat_archive.dart';
import 'chat_model_switch.dart';
import 'context_preview.dart';
import 'cx_entry.dart';
import 'design.dart';
import 'glyph.dart';
import 'effort_picker.dart';
import 'evidence_panel.dart';
import 'message_search.dart';
import 'model_picker.dart';
import 'model_providers.dart';
import 'next_question.dart';
import 'partial_reply.dart';
import 'parallel_panel.dart';
import 'phone_control.dart';
import 'prompt_picker.dart';
import 'reply_actions.dart';
import 'skill_panel.dart';
import 'study_agent.dart';
import 'task_inbox.dart';
import 'task_tools.dart';
import 'voice_composer.dart';

typedef ModelChoice = ({String provider, String model, String? account});
typedef ModelReply = ({String? answer, String? error});

/// Only the trusted host can issue a one-use operation after showing
/// provider, model and the exact question. Cancellation returns null.
/// Without an installed adapter the app omits both entries.
typedef ApprovedSend = Future<ModelReply> Function();
typedef ApprovedStream = ({
  Future<ModelReply> Function(ValueChanged<String>) start,
  VoidCallback stop,
});

class ModelSession {
  ModelSession(
    Iterable<String> ids,
    this.requestApproval, {
    this.requestWithEffort,
    this.reasoningLevels,
    this.requestStream,
    this.supportsStream,
    this.requestAgentTools,
    this.supportsAgentTools,
    this.requestWorker,
    this.taskQueue,
  }) : providers = List.unmodifiable(ids.where(_labels.containsKey).toSet());
  final List<String> providers;
  final Future<ApprovedSend?> Function(ModelChoice, String) requestApproval;
  final Future<ApprovedSend?> Function(ModelChoice, String, String)?
  requestWithEffort;
  final List<String> Function(String, String)? reasoningLevels;
  final Future<ApprovedStream?> Function(ModelChoice, String, String?)?
  requestStream;
  final bool Function(String, String)? supportsStream;
  final Future<AgentOperation?> Function(ModelChoice, AgentPlan, String?)?
  requestAgentTools;
  final bool Function(String, String, String?)? supportsAgentTools;
  final Future<WorkerPermit?> Function(ModelChoice, String, String?)?
  requestWorker;
  final TaskQueue Function(ModelChoice, Map<String, String>)? taskQueue;
  ModelChoice? _selected;
  int _selection = 0;
  ModelChoice? get selected => _selected;
  set selected(ModelChoice? value) {
    _selection++;
    _selected = value;
  }

  final _chats = <ModelChoice, _Chats>{};
  _Chats _chatsFor(ModelChoice choice) =>
      _chats.putIfAbsent(choice, _Chats.new);

  List<String> _levels(ModelChoice choice) {
    if (requestWithEffort == null || choice.account != null) return const [];
    final levels = reasoningLevels?.call(choice.provider, choice.model);
    return levels?.where(effortLabels.containsKey).toSet().toList() ?? const [];
  }

  /// The caller also checks the visible route and draft before dispatch.
  Future<ApprovedSend?> prepareConversation(ModelChoice choice, String text) =>
      _prepareBound(choice, text, () => selected == choice);

  Future<ApprovedSend?> _prepareBound(
    ModelChoice choice,
    String text,
    bool Function() owns,
  ) async {
    if (!providers.contains(choice.provider)) return null;
    final epoch = _selection;
    final chats = _chatsFor(choice);
    final thread = chats.current;
    // Returning to the same thread or level cannot revive an older consent.
    final generation = chats.generation;
    final effortGeneration = thread.effortGeneration;
    final level = thread.selectedEffort;
    final revision = thread.contextGeneration;
    bool valid() =>
        owns() &&
        thread.contextGeneration == revision &&
        _selection == epoch &&
        chats.generation == generation &&
        thread.effortGeneration == effortGeneration &&
        !thread.tools &&
        chats.current == thread &&
        thread.selectedEffort == level &&
        (level == null || _levels(choice).contains(level));
    if (!valid()) return null;
    final send = level == null
        ? await requestApproval(choice, text)
        : await requestWithEffort!(choice, text, level);
    if (send == null || !valid()) return null;
    var used = false;
    return () async {
      if (used || !valid()) return (answer: null, error: 'denied');
      used = true;
      return send();
    };
  }
}

class _Conversation {
  _Conversation({String? id})
    : id = id ?? 'chat-${DateTime.now().microsecondsSinceEpoch}-${_next++}';
  static int _next = 0;
  final String id;
  bool useNotes = true;
  bool autoCheck = false;
  ContextMode mode = ContextMode.standard;
  int contextGeneration = 0;
  String effort = 'none';
  // Legacy archives used "none" even for the provider default.
  // Only an explicit selection in this live conversation can override it.
  int effortGeneration = 0;
  String? _selectedEffort;
  String? get selectedEffort => _selectedEffort;
  set selectedEffort(String? value) {
    effortGeneration++;
    _selectedEffort = value;
  }

  String? customTitle;
  final history = <StudyTurn>[];
  // A visible, incomplete response is never a turn, even after cancellation.
  ReplyDraft? partial;

  factory _Conversation.restore(ArchivedChat item) {
    final chat = _Conversation(id: item.id)
      ..useNotes = item.useNotes
      ..effort = item.effort
      ..customTitle = item.title;
    for (int i = item.turns.length - 2; i >= 0; i -= 2) {
      chat.history.add((question: item.turns[i], answer: item.turns[i + 1]));
    }
    return chat;
  }

  ArchivedChat archive() => ArchivedChat(
    id: id,
    effort: effort,
    useNotes: useNotes,
    title: customTitle,
    turns: [
      for (final pair in history.reversed) ...[pair.question, pair.answer],
    ],
  );

  String draft = '';
  String nextQuestion = '';
  // One-off tools use confirmStudy, never the conversation's effort adapter.
  bool _tools = false;
  bool get tools => _tools;
  set tools(bool value) {
    if (_tools != value) effortGeneration++;
    _tools = value;
  }

  Set<TaskTool>? taskTools;
  bool get continuous => taskTools != null;
  String? error;

  bool get empty =>
      history.isEmpty &&
      draft.trim().isEmpty &&
      partial == null &&
      nextQuestion.trim().isEmpty;
  String get title =>
      (history.isEmpty
              ? partial?.question ??
                    (draft.trim().isEmpty ? nextQuestion : draft)
              : history.last.question)
          .trim()
          .split('\n')
          .first;
}

/// Each model/account gets its own client, revision and in-memory drafts.
class _Chats {
  TaskQueue? queue;
  String? queueWarning;
  LocalArchive? archive;
  bool initialized = false;
  String? warning;

  Future<void> restore(ModelChoice choice) async {
    if (initialized) return;
    initialized = true;
    busy.value = true;
    final store = LocalArchive(choice.provider, choice.model, choice.account);
    try {
      final saved = await store.load();
      recent.addAll(saved.map(_Conversation.restore));
      archive = store;
    } catch (_) {
      // Never overwrite an archive we could not decrypt or read.
      warning = '未能读取本机归档。本次仅临时对话，请重启后重试。';
    } finally {
      busy.value = false;
    }
  }

  List<ArchivedChat> get snapshot => [
    for (final chat in recent)
      if (chat.history.isNotEmpty) chat.archive(),
  ];

  Future<void> persist() async {
    final store = archive;
    if (store == null) return;
    remember();
    try {
      await store.save(snapshot);
      warning = null;
    } catch (_) {
      warning = '本次更改未能保存到本机。请检查容量或删除旧对话。';
    }
  }

  PlanFor planner(String question) {
    final enabled = archive != null && current.useNotes;
    final notes = archive?.notes ?? const <String>[];
    final history = List.of(current.history);
    return (mode) => planContext(
      question: question,
      enabled: enabled,
      notes: notes,
      newestFirst: history,
      mode: mode,
    );
  }

  String prompt(String question) => planner(question)(current.mode).prompt;

  final recent = <_Conversation>[];
  final busy = ValueNotifier(false);
  int generation = 0;
  _Conversation _current = _Conversation();
  _Conversation get current => _current;
  set current(_Conversation value) {
    generation++;
    _current = value;
  }

  void remember() {
    recent.remove(current);
    if (!current.empty) recent.insert(0, current);
  }

  void open(_Conversation? next) {
    remember();
    current = next ?? _Conversation();
  }
}

class ModelScope extends InheritedWidget {
  const ModelScope({
    required this.session,
    this.prompts,
    required super.child,
    super.key,
  });
  final PromptLibrary Function(ModelChoice)? prompts;
  final ModelSession session;
  static ModelSession? of(BuildContext c) {
    final value = c.dependOnInheritedWidgetOfExactType<ModelScope>()?.session;
    return value == null || value.providers.isEmpty ? null : value;
  }

  @override
  bool updateShouldNotify(ModelScope old) =>
      session != old.session || prompts != old.prompts;
}

const _labels = {
  'deepseek': 'DeepSeek',
  'qwen': '通义千问',
  'bailianPlan': '百炼 Coding Plan',
  'kimi': 'Kimi',
  'zhipu': '智谱',
  'zhipuCoding': '智谱 Coding',
  'siliconFlow': '硅基流动',
  'ark': '火山方舟',
  'arkCoding': '方舟 Coding',
  'arkAgent': '方舟 Agent',
  'minimax': 'MiniMax',
  'stepFun': '阶跃星辰',
  'hunyuan': '腾讯混元',
  'qianfan': '百度千帆',
  'openRouter': 'OpenRouter',
  'openCodeGo': 'OpenCode Go',
  'anthropic': 'Anthropic',
  'gemini': 'Gemini',
  'openai': 'OpenAI',
  'xai': 'xAI',
  'mistral': 'Mistral',
  'groq': 'Groq',
  'cloudflare': 'Cloudflare',
};

class ModelSettings extends StatefulWidget {
  const ModelSettings(this.session, {this.local, super.key});
  final ModelChoice? local;
  final ModelSession session;
  @override
  State<ModelSettings> createState() => _ModelSettingsState();
}

class _ModelSettingsState extends State<ModelSettings> {
  late final current = widget.local ?? widget.session.selected;
  late String provider = current?.provider ?? widget.session.providers.first;
  late final model = TextEditingController(text: current?.model);
  late final account = TextEditingController(text: current?.account);
  final form = GlobalKey<FormState>();

  bool loading = true;
  bool busy = false;
  bool saved = false;
  bool connected = false;
  final modelFocus = FocusNode();
  ({String provider, String model})? remembered;
  bool get canFetch => connected && ModelPicker.supported.contains(provider);
  String? warning;

  @override
  void initState() {
    super.initState();
    restore();
  }

  Future<void> restore() async {
    try {
      final pair = await modelDirectory
          .invokeMapMethod<String, String>('load')
          .timeout(const Duration(seconds: 4));
      if (!mounted) return;
      connected = pair != null;
      saved = pair != null && pair.isNotEmpty;
      if (current == null &&
          saved &&
          widget.session.providers.contains(pair!['provider'])) {
        provider = pair['provider']!;
        model.text = pair['model']!;
        remembered = (provider: provider, model: model.text);
      }
    } on PlatformException catch (e) {
      connected = e.code == 'storage';
      if (connected) warning = '未能读取上次选择，仍可手动设置。';
    } catch (_) {
      connected = false;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> clearChoice() async {
    if (widget.local != null) return;
    setState(() => busy = true);
    try {
      await modelDirectory
          .invokeMethod<void>('clear')
          .timeout(const Duration(seconds: 4));
      if (!mounted) return;
      widget.session.selected = null;
      saved = false;
      remembered = null;
      warning = null;
      provider = widget.session.providers.first;
      model.clear();
      account.clear();
    } catch (_) {
      warning = '未能清除上次选择，请重试。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> selectModel() async {
    FocusScope.of(context).unfocus();
    final original = provider;
    final id = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ModelPicker(original, _labels[original]!, model.text.trim()),
      ),
    );
    if (!mounted || id == null || provider != original) return;
    if (id == ModelPicker.manual) {
      modelFocus.requestFocus();
      return;
    }
    model.text = id;
  }

  Future<void> useModel() async {
    if (busy) return;
    if (!form.currentState!.validate()) {
      if (model.text.trim().isEmpty) modelFocus.requestFocus();
      return;
    }
    final choice = (
      provider: provider,
      model: model.text.trim(),
      account: provider == 'cloudflare' ? account.text.trim() : null,
    );
    if (widget.local != null) {
      Navigator.pop(context, choice);
      return;
    }
    if (connected) {
      setState(() => busy = true);
      try {
        await modelDirectory
            .invokeMethod<void>('save', {
              'provider': choice.provider,
              'model': choice.model,
            })
            .timeout(const Duration(seconds: 4));
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('未能确认保存，本次仍可使用')));
        }
      }
      if (!mounted) return;
    }
    widget.session.selected = choice;
    Navigator.pop(context);
  }

  @override
  void dispose() {
    modelFocus.dispose();
    account.dispose();
    model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(title: Text(widget.local == null ? '模型服务' : '切换模型')),
    body: PopScope(
      canPop: !busy,
      child: loading || busy
          ? const Center(child: CircularProgressIndicator())
          : settings(c),
    ),
  );

  void changeProvider(String id) {
    FocusScope.of(context).unfocus();
    if (id == provider) return;
    setState(() {
      provider = id;
      model.clear();
      account.clear();
    });
  }

  Widget providers(ValueChanged<String> choose) => ModelProviders(
    providers: widget.session.providers,
    labels: _labels,
    selected: provider,
    directory: connected,
    onSelect: choose,
  );

  Future<void> pickProvider() async {
    FocusScope.of(context).unfocus();
    final id = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: paper(context),
      builder: (c) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
        child: FractionallySizedBox(
          heightFactor: .88,
          child: SafeArea(
            top: false,
            child: providers((value) => Navigator.pop(c, value)),
          ),
        ),
      ),
    );
    if (mounted && id != null) changeProvider(id);
  }

  Widget settings(BuildContext c) {
    final wide = MediaQuery.sizeOf(c).width >= 840;
    final local = widget.local != null;
    final editor = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: fields(c, wide)),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: FilledButton(
            onPressed: useModel,
            child: Text(local ? '仅在本次对话使用' : '设为默认模型'),
          ),
        ),
      ],
    );
    return SafeArea(
      child: Row(
        children: [
          if (wide) ...[
            SizedBox(width: 272, child: providers(changeProvider)),
            VerticalDivider(width: 1, color: line(c)),
          ],
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: editor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget summary(BuildContext c) {
    final active = widget.local ?? widget.session.selected;
    final source = active?.provider ?? remembered?.provider;
    final id = active?.model ?? remembered?.model;
    final scope = widget.local != null
        ? '本次对话'
        : active != null
        ? '默认模型'
        : '上次选择';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: Theme.of(c).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        child: source == null
            ? Glyph(Icons.forum_outlined, color: accent(c), size: 25)
            : ProviderMark(source, _labels[source]!, active: true),
      ),
      title: Text(
        source == null ? '默认模型' : '$scope · ${_labels[source]}',
        style: Theme.of(c).textTheme.bodyMedium?.copyWith(color: muted(c)),
      ),
      subtitle: Text(
        id ?? '选择对话模型',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(c).textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w600,
          color: ink(c),
          fontFamily: id == null ? null : 'monospace',
        ),
      ),
    );
  }

  InputDecoration input(BuildContext c, String hint) => InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(color: muted(c)),
    filled: true,
    fillColor: paper(c),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: line(c)),
    ),
    errorMaxLines: 2,
  );

  Widget fields(BuildContext c, bool wide) {
    final name = _labels[provider]!;
    return Form(
      key: form,
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            summary(c),
            const SizedBox(height: 24),
            const Text('服务商', style: rowTitle),
            const SizedBox(height: 10),
            Material(
              color: paper(c),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(panelRadius),
                side: BorderSide(color: line(c)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  ListTile(
                    leading: ProviderMark(provider, name, active: true),
                    title: Text(name),
                    minTileHeight: 68,
                    trailing: wide
                        ? null
                        : const Glyph(Icons.unfold_more_rounded),
                    onTap: wide ? null : pickProvider,
                  ),
                  if (canFetch) ...[
                    Divider(height: 1, indent: 16, color: line(c)),
                    ListTile(
                      leading: SizedBox(
                        width: 38,
                        child: Center(
                          child: Glyph(
                            Icons.view_list_outlined,
                            color: accent(c),
                            size: 21,
                          ),
                        ),
                      ),
                      title: Text(
                        '获取模型',
                        style: rowTitle.copyWith(color: accent(c)),
                      ),
                      subtitle: Text(
                        provider == 'openRouter' ? '公开目录，无需密钥' : '查询时在弹窗中输入密钥',
                      ),
                      trailing: const Glyph(Icons.chevron_right_rounded),
                      onTap: selectModel,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('模型 ID', style: rowTitle),
                Text('请勿填写密钥', style: TextStyle(color: muted(c))),
              ],
            ),
            const SizedBox(height: 10),
            TextFormField(
              key: ValueKey(provider),
              focusNode: modelFocus,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              controller: model,
              autocorrect: false,
              enableIMEPersonalizedLearning: false,
              decoration: input(c, canFetch ? '从目录选择或手动填写' : '填写服务商提供的模型 ID'),
              validator: (value) {
                final id = value?.trim() ?? '';
                final shape = provider == 'gemini'
                    ? RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}$')
                    : RegExp(r'^[a-zA-Z0-9@][a-zA-Z0-9._:/@-]{0,159}$');
                return !shape.hasMatch(id) || id.toLowerCase().startsWith('sk-')
                    ? '请输入有效的模型 ID'
                    : null;
              },
            ),
            if (provider == 'cloudflare') ...[
              const SizedBox(height: 20),
              const Text('Cloudflare 账号编号', style: rowTitle),
              const SizedBox(height: 10),
              TextFormField(
                controller: account,
                autocorrect: false,
                enableIMEPersonalizedLearning: false,
                decoration: input(c, '32 位十六进制账号编号'),
                validator: (v) =>
                    RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(v?.trim() ?? '')
                    ? null
                    : '请输入 32 位十六进制账号编号',
              ),
            ],
            const SizedBox(height: 20),
            Divider(height: 1, color: line(c)),
            const SizedBox(height: 16),
            Text(
              widget.local != null
                  ? '默认模型不变。历史与记忆按模型和账号分开。'
                  : connected
                  ? '本机只记住服务商和模型 ID。'
                  : '模型目录暂不可用，手填选择仅本次有效。',
              style: TextStyle(color: muted(c), height: 1.6),
            ),
            const SizedBox(height: 8),
            Text(
              '每次发送前需核对原文并输入密钥，可能产生费用。',
              style: TextStyle(color: muted(c), height: 1.6),
            ),
            if (warning != null)
              Text(
                warning!,
                style: TextStyle(color: Theme.of(c).colorScheme.error),
              ),
            if (widget.local == null && (saved || warning != null))
              TextButton(onPressed: clearChoice, child: const Text('清除上次选择')),
          ],
        ),
      ),
    );
  }
}

Future<void> modelChat(
  BuildContext c,
  ModelSession session, {
  TextEditingController? homeDraft,
}) async {
  final question = homeDraft?.text;
  if (session.selected == null) {
    await Navigator.push<void>(
      c,
      MaterialPageRoute(builder: (_) => ModelSettings(session)),
    );
  }
  final choice = session.selected;
  if (!c.mounted ||
      ModalRoute.isCurrentOf(c) != true ||
      ModelScope.of(c) != session ||
      choice == null ||
      !session.providers.contains(choice.provider)) {
    return;
  }
  if (homeDraft != null && question != null) {
    if (question.trim().isEmpty || homeDraft.text != question) return;
    final chats = session._chatsFor(choice);
    if (chats.busy.value) {
      ScaffoldMessenger.of(c)
          .showSnackBar(const SnackBar(content: Text('模型对话正忙，草稿已保留，请稍后重试。')));
      return;
    }
    // Keep the previous thread, its draft and tool selection separate.
    chats.open(null);
    chats.current.draft = question;
    homeDraft.clear();
  }
  await Navigator.push<void>(
    c,
    MaterialPageRoute(builder: (_) => _Chat(session)),
  );
}

class _Chat extends StatefulWidget {
  const _Chat(this.session);
  final ModelSession session;
  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> {
  late final global = widget.session.selected!;
  late final int openedAt;
  late ModelChoice choice = global;
  late _Chats chats = widget.session._chatsFor(choice);
  bool get sameSelection =>
      widget.session._selection == openedAt &&
      widget.session.selected == global;
  late final input = TextEditingController(text: chats.current.draft);
  AgentRun? task;
  TaskBinding? binding;
  TaskQueue? get queue => chats.queue ??= widget.session.taskQueue?.call(
    choice,
    TaskTool.catalogue(TaskTool.defaults),
  );
  VoidCallback? stopReply;
  AgentRun? completed;
  int completedAt = 0;
  bool get busy => chats.busy.value || task != null;
  String? get error => chats.current.error;
  set error(String? value) => chats.current.error = value;

  @override
  void initState() {
    super.initState();
    openedAt = widget.session._selection;
    chats.restore(choice);
    input.addListener(saveDraft);
    chats.busy.addListener(refresh);
  }

  int _revision = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final detached = ModelScope.of(context) != widget.session;
    if (detached && task != null) {
      final owner = chats;
      binding = null;
      task!.stop(RunIssue.changed);
      task = null;
      owner.current.error = '模型服务已切换，任务已停止。草稿已保留。';
      // A replaced host must retire pending results even if it later returns.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        owner.busy.value = false;
      });
    }
    if (detached || ModalRoute.isCurrentOf(context) != true) {
      _revision++;
      final stop = stopReply;
      if (stop != null) Future.microtask(stop);
      if (task?.phase == RunPhase.planning ||
          task?.phase == RunPhase.proposed) {
        task?.pause();
        keepTask();
      }
    }
  }

  @override
  void deactivate() {
    _revision++;
    super.deactivate();
  }

  void saveDraft() {
    if (chats.current.draft != input.text) _revision++;
    chats.current.draft = input.text;
  }

  void refresh() {
    if (input.text != chats.current.draft) input.text = chats.current.draft;
    setState(() {});
  }

  @override
  void dispose() {
    if (task != null && !task!.closed) {
      task!.pause();
      keepTask();
    }
    task?.stop();
    chats.busy.removeListener(refresh);
    stopReply?.call();
    if (task != null) chats.busy.value = false;
    input.dispose();
    super.dispose();
  }

  void switchChat([_Conversation? next]) {
    if (busy ||
        next == chats.current ||
        (next == null && chats.current.empty)) {
      return;
    }
    FocusScope.of(context).unfocus();
    chats.open(next);
    completed = null;
    refresh();
  }

  Future<void> manage() async {
    final archive = chats.archive;
    if (busy || archive == null) return;
    chats.current.contextGeneration++;
    final id = await archive.manage(
      context,
      chats.snapshot,
      onDelete: (id) async {
        // The archive removed this thread's tasks under a fresh revision.
        chats.queue = null;
        chats.recent.removeWhere((c) => c.id == id);
        if (chats.current.id == id) {
          final draft = chats.current.draft;
          chats.current = _Conversation()..draft = draft;
        }
        if (mounted) refresh();
      },
    );
    if (!mounted) return;
    final found = chats.recent.where((c) => c.id == id).firstOrNull;
    if (found != null) switchChat(found);
    refresh();
  }

  Future<void> toggleMemory() async {
    if (busy || chats.archive == null) return;
    chats.busy.value = true;
    chats.current.contextGeneration++;
    chats.current.useNotes = !chats.current.useNotes;
    if (chats.current.history.isNotEmpty) await chats.persist();
    chats.busy.value = false;
  }

  Future<void> searchMessages() async {
    final thread = chats.current;
    final epoch = widget.session._selection;
    final before = input.text;
    final count = thread.history.length;
    if (busy || count == 0) return;
    final quote = await findChatMessage(
      context,
      thread.history,
      8000 - before.length - (before.isEmpty ? 1 : 3),
    );
    if (quote == null ||
        !mounted ||
        busy ||
        !current(thread, before) ||
        epoch != widget.session._selection ||
        thread.history.length != count) {
      return;
    }
    insertExcerpt(quote);
  }

  Future<void> preview() async {
    final thread = chats.current;
    final question = input.text;
    final before = choice;
    final level = thread.selectedEffort;
    final mode = thread.mode;
    final revision = thread.contextGeneration;
    bool valid() =>
        mounted &&
        !busy &&
        !thread.tools &&
        !thread.continuous &&
        before == choice &&
        thread.contextGeneration == revision &&
        thread.selectedEffort == level &&
        current(thread, question);
    if (!valid()) return;
    FocusScope.of(context).unfocus();
    final picked = await previewContext(
      context,
      label(choice),
      thread.useNotes,
      mode,
      chats.planner(question),
    );
    if (picked == null ||
        picked.mode == mode ||
        !valid() ||
        chats.planner(question)(picked.mode).prompt != picked.prompt) {
      return;
    }
    thread.contextGeneration++;
    setState(() => thread.mode = picked.mode);
  }

  Future<void> showHistory() async {
    FocusScope.of(context).unfocus();
    chats.remember();
    final next = await showModalBottomSheet<_Conversation>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      backgroundColor: paper(context),
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Flexible(child: Text('历史对话', style: rowTitle)),
                if (chats.current.history.isNotEmpty)
                  IconButton(
                    tooltip: '查找当前对话',
                    icon: const Glyph(Icons.search_rounded),
                    onPressed: () {
                      Navigator.pop(c);
                      searchMessages();
                    },
                  ),
              ],
            ),
            if (chats.archive != null)
              TextButton.icon(
                icon: const Glyph(Icons.search_rounded, size: 18),
                label: const Text('搜索历史与管理记忆'),
                onPressed: () {
                  Navigator.pop(c);
                  manage();
                },
              ),
            if (chats.recent.isEmpty)
              Padding(
                padding: const EdgeInsets.all(28),
                child: Text('当前模型还没有对话', style: TextStyle(color: muted(c))),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(12),
                  itemCount: chats.recent.length,
                  itemBuilder: (_, i) {
                    final entry = chats.recent[i];
                    return ListTile(
                      selected: entry == chats.current,
                      selectedTileColor: Theme.of(c)
                          .colorScheme
                          .secondaryContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      leading: Glyph(
                        entry.draft.trim().isEmpty
                            ? Icons.chat_bubble_outline
                            : Icons.edit_note_rounded,
                      ),
                      title: Text(
                        entry.customTitle ?? entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        [
                          if (entry.draft.trim().isNotEmpty) '草稿',
                          if (entry.nextQuestion.trim().isNotEmpty) '下一问',
                          if (entry.history.isNotEmpty)
                            '${entry.history.length} 轮问答',
                        ].join(' · '),
                      ),
                      trailing: entry == chats.current
                          ? const Glyph(Icons.check_rounded)
                          : null,
                      onTap: () => Navigator.pop(c, entry),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
    if (mounted && next != null) switchChat(next);
  }

  bool current(_Conversation thread, String question) =>
      mounted &&
      ModalRoute.of(context)?.isCurrent == true &&
      ModelScope.of(context) == widget.session &&
      sameSelection &&
      chats.current == thread &&
      input.text == question;

  Future<ApprovedSend?> prepare(String text) {
    final target = choice;
    final revision = _revision;
    return widget.session._prepareBound(
      target,
      text,
      () =>
          mounted && sameSelection && choice == target && _revision == revision,
    );
  }

  String label(ModelChoice model) {
    final id = model.account;
    final suffix = id == null || id.length < 4
        ? ''
        : ' · …${id.substring(id.length - 4)}';
    return '${_labels[model.provider]}$suffix · ${model.model}';
  }

  Future<void> changeModel({bool reset = false}) async {
    final source = choice;
    final thread = chats.current;
    final level = thread.selectedEffort;
    final draft = input.text;
    bool valid() =>
        !busy &&
        choice == source &&
        thread.selectedEffort == level &&
        current(thread, draft);
    if (!valid()) return;
    FocusScope.of(context).unfocus();
    final target = reset
        ? global
        : await Navigator.push<ModelChoice>(
            context,
            MaterialPageRoute(
              builder: (_) => ModelSettings(widget.session, local: source),
            ),
          );
    if (!mounted ||
        target == null ||
        target == source ||
        !valid() ||
        !widget.session.providers.contains(target.provider)) {
      return;
    }
    final copy = draft.trim().isEmpty
        ? false
        : await confirmCarry(context, label(target));
    if (copy == null || !valid()) return;
    final next = widget.session._chatsFor(target);
    if (next.busy.value) {
      setState(() => error = '目标模型正忙，请稍后切换。');
      return;
    }
    chats.busy.removeListener(refresh);
    chats.remember();
    _revision++;
    completed = null;
    choice = target;
    chats = next;
    if (copy) {
      chats.open(null);
      chats.current.draft = draft;
    }
    chats.restore(choice);
    chats.busy.addListener(refresh);
    refresh();
  }

  WorkerRoute? workerRoute() {
    final session = widget.session;
    final approve = session.requestWorker;
    if (approve == null) return null;
    final source = choice;
    final thread = chats.current;
    final generation = chats.generation;
    final revision = thread.effortGeneration;
    final effort = thread.selectedEffort;
    final settings = thread.contextGeneration;
    bool bound() =>
        mounted &&
        !busy &&
        sameSelection &&
        session == widget.session &&
        choice == source &&
        chats.generation == generation &&
        chats.current == thread &&
        thread.effortGeneration == revision &&
        thread.contextGeneration == settings &&
        (effort == null || session._levels(choice).contains(effort));
    return (
      label: label(source),
      attached: (c) => ModelScope.of(c) == session,
      bound: bound,
      approve: (text) async {
        if (!bound()) return null;
        final permit = await approve(source, text, effort);
        if (bound()) return permit;
        permit?.stop();
        return null;
      },
    );
  }

  Future<void> addStudy() async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    final thread = chats.current;
    final before = input.text;
    final session = widget.session;
    final epoch = session._selection;
    final levels = session._levels(choice);
    final target = choice;
    final generation = chats.generation;
    final scope = context.dependOnInheritedWidgetOfExactType<ModelScope>();
    final prompts = scope?.prompts;
    final action = await studyActions(
      context,
      supportsTools(choice.provider, choice.account),
      thread.tools,
      prompts: prompts != null,
      parallel: session.requestWorker != null,
      autoCheck: session.requestWorker == null ? null : thread.autoCheck,
      queue: widget.session.taskQueue != null,
      modelTile: (c) => ChatModelTile(
        label(choice),
        () => Navigator.pop(c, StudyAction.model),
      ),
      effortTile: levels.isEmpty
          ? null
          : (c) => EffortTile(
              model: choice.model,
              level: thread.selectedEffort,
              tools: thread.tools,
              onTap: () => Navigator.pop(c, StudyAction.effort),
            ),
    );
    if (!mounted || action == null || busy || !current(thread, before)) return;
    if (action == StudyAction.queue) return inbox();
    if (action == StudyAction.model) return changeModel();
    if (action == StudyAction.autoCheck) {
      if (session.requestWorker != null &&
          session == widget.session &&
          target == choice &&
          generation == chats.generation) {
        setState(() => thread.autoCheck = !thread.autoCheck);
      }
      return;
    }
    if (action == StudyAction.parallel) {
      final host = workerRoute();
      if (host == null ||
          session != widget.session ||
          target != choice ||
          generation != chats.generation ||
          !host.bound()) {
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ParallelPanel(
            host,
            before,
            review: (run) => EvidencePanel(
              host,
              run.goal,
              run.summary!,
              [
                for (final (i, _) in run.tasks.indexed)
                  if (run.answer(i) case final text?)
                    (label: '分工 ${i + 1}', text: text),
              ],
              inline: true,
              automatic: thread.autoCheck,
            ),
          ),
        ),
      );
      return;
    }
    if (action == StudyAction.skills && !thread.tools) {
      final level = thread.effortGeneration;
      final rev = thread.contextGeneration;
      bool bound() =>
          mounted &&
          !busy &&
          sameSelection &&
          context.getInheritedWidgetOfExactType<ModelScope>() == scope &&
          session == widget.session &&
          session._selection == epoch &&
          choice == target &&
          chats.generation == generation &&
          chats.current == thread &&
          !thread.tools &&
          thread.effortGeneration == level &&
          thread.contextGeneration == rev &&
          thread.draft == before &&
          input.text == before;
      if (!bound()) return;
      final output = await Navigator.push<String>(
        context,
        MaterialPageRoute(
          builder: (_) => SkillPanel(
            current: bound,
            library: prompts == null ? null : () => prompts(target),
            prepare: (text) async {
              if (!bound()) return null;
              final action = await session._prepareBound(target, text, bound);
              if (action == null || !bound()) return null;
              return () async => (await action()).answer;
            },
          ),
        ),
      );
      if (output != null && bound() && current(thread, before)) {
        insertExcerpt(output);
      }
      return;
    }
    if (action == StudyAction.prompt && prompts != null) {
      bool bound() =>
          mounted &&
          !busy &&
          sameSelection &&
          context.getInheritedWidgetOfExactType<ModelScope>() == scope &&
          session == widget.session &&
          session._selection == epoch &&
          choice == target &&
          chats.generation == generation &&
          chats.current == thread &&
          thread.draft == before &&
          input.text == before;
      if (!bound()) return;
      final room = 8000 - before.length - (before.isEmpty ? 1 : 3);
      final text = await pickPrompt(context, prompts(target), bound, room);
      if (text != null && bound() && current(thread, before)) {
        insertExcerpt(text);
      }
      return;
    }
    if (action == StudyAction.effort) {
      bool canChange() =>
          mounted &&
          !busy &&
          !thread.tools &&
          widget.session == session &&
          session._selection == epoch &&
          current(thread, before);
      if (!canChange()) return;
      final picked = await pickEffort(context, levels, thread.selectedEffort);
      if (picked == null || !canChange()) return;
      if (picked != 'default' && !session._levels(choice).contains(picked)) {
        return;
      }
      setState(
        () => thread.selectedEffort = picked == 'default' ? null : picked,
      );
      return;
    }
    if (action == StudyAction.tools) {
      thread.taskTools = null;
      setState(() => thread.tools = !thread.tools);
      return;
    }
    if (action == StudyAction.continuous) {
      thread.tools = false;
      setState(() => thread.taskTools ??= TaskTool.defaults);
      return;
    }
    final excerpt = await studyExcerpt(context, action);
    if (!mounted || excerpt == null || busy || !current(thread, before)) return;
    insertExcerpt(excerpt);
  }

  Future<void> branchAt(int index) async {
    final group = chats;
    final thread = group.current;
    final store = group.archive;
    final before = input.text;
    final selection = widget.session._selection;
    bool valid() =>
        mounted &&
        chats == group &&
        selection == widget.session._selection &&
        current(thread, before) &&
        index >= 0 &&
        index < thread.history.length;
    if (store == null || busy || !valid()) return;
    final count = thread.history.length - index;
    final focus = thread.history[index];
    final approved = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: const Text('从这里新建对话？'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(focus.question, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 12),
            Text('复制到此为止的 $count 轮问答，沿用记忆开关。原对话和草稿会保留。'),
            const SizedBox(height: 8),
            const Text('新对话独立保存在本机。以后删除原对话时，副本也要单独删除。'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('新建分支'),
          ),
        ],
      ),
    );
    if (approved != true ||
        busy ||
        !valid() ||
        count != thread.history.length - index ||
        focus != thread.history[index]) {
      return;
    }
    final name = focus.question.trim().split('\n').first.characters.take(22);
    final copy = _Conversation()
      ..useNotes = thread.useNotes
      ..customTitle = '分支 · 第 $count 轮 · $name'
      ..history.addAll(thread.history.skip(index));
    group.busy.value = true;
    try {
      group.remember();
      await store.save([copy.archive(), ...group.snapshot]);
      group.recent.insert(0, copy);
    } catch (_) {
      if (valid()) {
        setState(() => error = '无法保存分支，请检查本机存储空间或历史容量。');
      }
      return;
    } finally {
      group.busy.value = false;
    }
    if (valid()) switchChat(copy);
  }

  void checkTurn(StudyTurn pair, int index, {bool automatic = false}) {
    if (!mounted || !current(chats.current, input.text) || busy) return;
    final history = chats.current.history;
    if (index < 0 || index >= history.length || history[index] != pair) return;
    final host = workerRoute();
    if (host == null || !host.bound()) return;
    final run =
        completedAt == history.length - index &&
            completed?.answer == pair.answer &&
            completed?.goal == pair.question
        ? completed
        : null;
    final goal = [pair.question, if (run != null) ...run.revisions].join('\n');
    final sources = <CheckSource>[
      if (run != null)
        for (final (i, r) in run.results.indexed)
          (
            label: '第 ${i + 1} 步 · ${proposalLabels[r.tool] ?? '用户补充'}',
            text: r.text,
          ),
    ];
    FocusScope.of(context).unfocus();
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => EvidencePanel(
          host,
          goal,
          pair.answer,
          sources,
          automatic: automatic,
        ),
      ),
    );
  }

  Widget actionsFor(StudyTurn pair, int index) {
    final thread = chats.current;
    final epoch = widget.session._selection;
    return ReplyActions(
      verify: widget.session.requestWorker == null
          ? null
          : () => checkTurn(pair, index),
      question: pair.question,
      answer: pair.answer,
      branch: chats.archive == null ? null : () => branchAt(index),
      draft: () => input.text,
      current: () =>
          mounted &&
          !busy &&
          epoch == widget.session._selection &&
          current(thread, input.text) &&
          thread.history.contains(pair),
      append: (text) {
        input.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
        setState(() => error = null);
      },
    );
  }

  Future<void> chooseTaskTools() async {
    if (!mounted || busy) return;
    final session = widget.session;
    final thread = chats.current;
    final selected = thread.taskTools;
    final draft = input.text;
    final source = choice;
    final generation = chats.generation;
    final effort = thread.effortGeneration;
    bool valid() =>
        mounted &&
        !busy &&
        widget.session == session &&
        choice == source &&
        generation == chats.generation &&
        effort == thread.effortGeneration &&
        identical(thread.taskTools, selected) &&
        current(thread, draft);
    if (selected == null || !valid()) return;
    FocusScope.of(context).unfocus();
    final next = await pickTaskTools(context, selected);
    if (next == null || next.isEmpty || !valid()) return;
    setState(() => thread.taskTools = next);
  }

  void insertExcerpt(String excerpt) {
    final before = input.text;
    final next = before.isEmpty ? '$excerpt\n' : '$before\n\n$excerpt\n';
    input.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    setState(() => error = next.length > 8000 ? '草稿超过 8000 字，请精简后发送。' : null);
  }

  void keepTask({bool done = false}) {
    final link = binding;
    if (link == null) return;
    if (done) binding = null;
    final owner = chats;
    final write = done ? link.discard() : link.save();
    write.catchError((Object _) {
      owner.queueWarning = done ? '未能移除任务，请在队列中核对。' : '未能保存最新进度。请检查敏感内容和队列容量。';
      if (mounted && owner == chats) setState(() {});
    });
  }

  bool Function() taskOwner(
    _Conversation thread,
    String question,
    bool native,
  ) {
    final session = widget.session;
    final selection = session._selection;
    final source = choice;
    final generation = chats.generation;
    final effort = thread.effortGeneration;
    return () =>
        mounted &&
        widget.session == session &&
        ModelScope.of(context) == session &&
        sameSelection &&
        choice == source &&
        session._selection == selection &&
        chats.generation == generation &&
        thread.effortGeneration == effort &&
        chats.current == thread &&
        (!native || nativeTools) &&
        input.text == question;
  }

  Future<void> inbox() async {
    final store = queue;
    if (store == null) return;
    final session = widget.session;
    final source = choice;
    final generation = chats.generation;
    final before = input.text;
    final active = chats.current;
    bool bound() =>
        mounted &&
        !busy &&
        sameSelection &&
        session == widget.session &&
        choice == source &&
        chats.generation == generation &&
        chats.current == active &&
        context.getInheritedWidgetOfExactType<ModelScope>()?.session ==
            session &&
        input.text == before;
    bool valid() => bound() && ModalRoute.isCurrentOf(context) == true;
    try {
      final rows = await store.load();
      if (!mounted || !valid()) return;
      final item = await showTaskInbox(
        context,
        store,
        label(source),
        active.id,
        rows,
        bound,
      );
      if (item == null || !valid()) return;
      final thread = active.id == item.chat
          ? active
          : chats.recent.where((e) => e.id == item.chat).firstOrNull ??
                _Conversation(id: item.chat);
      if (thread.draft.isNotEmpty && thread.draft != item.goal ||
          thread.tools ||
          thread.continuous) {
        setState(() => error = '原对话有其他草稿或工具设置，处理后再恢复。');
        return;
      }
      bool supported() =>
          (item.effort == null ||
              session._levels(choice).contains(item.effort)) &&
          (!item.nativeTools || nativeAt(item.effort));
      if (!supported()) {
        setState(() => error = '当前模型不支持保存时的工具或推理强度。');
        return;
      }
      final draft = thread.draft;
      final effort = thread.effortGeneration;
      bool canOpen() =>
          valid() &&
          thread.draft == draft &&
          thread.effortGeneration == effort &&
          supported();
      bool attached = false;
      final restored = await store.resume(
        item,
        chat: thread.id,
        effort: item.effort,
        nativeTools: item.nativeTools,
        current: () =>
            attached ? _taskCurrent() && current(thread, item.goal) : canOpen(),
      );
      if (!canOpen()) return;
      if (thread != active) chats.open(thread);
      thread.selectedEffort = item.effort;
      thread.draft = item.goal;
      input.text = item.goal;
      binding = restored;
      task = restored.run;
      _taskCurrent = taskOwner(thread, item.goal, item.nativeTools);
      attached = true;
      completed = null;
      chats.queueWarning = error = null;
      chats.busy.value = true;
    } catch (_) {
      if (valid()) setState(() => error = '任务队列不可用或已变化，请重新打开。');
    }
  }

  Future<void> send() async {
    final question = input.text;
    if (busy || question.trim().isEmpty) return;
    if (ModelScope.of(context) != widget.session ||
        !sameSelection ||
        !widget.session.providers.contains(choice.provider)) {
      setState(() => error = '模型设置已更改，请重新进入对话。');
      return;
    }
    FocusScope.of(context).unfocus();
    if (chats.current.continuous) {
      final thread = chats.current;
      final native = nativeTools;
      try {
        final owns = taskOwner(thread, question, native);
        _taskCurrent = owns;
        task = AgentRun(
          question,
          TaskTool.catalogue(thread.taskTools!),
          () => owns() && current(thread, question),
          nativeTools: native,
        );
        binding = queue?.track(thread.id, thread.selectedEffort, task!);
        chats.queueWarning = null;
        keepTask();
        completed = null;
        chats.busy.value = true;
        thread.taskTools = null;
        error = null;
      } on FormatException {
        error = '请精简到 1800 字以内，去掉链接和敏感内容。';
      }
      setState(() {});
      return;
    }
    if (looksLikeCxQuery(question)) {
      final local = await chooseCx(context);
      if (!mounted ||
          local == null ||
          busy ||
          input.text != question ||
          ModelScope.of(context) != widget.session ||
          !sameSelection ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      if (local) {
        await openCx(context, query: question);
        return;
      }
    }
    final thread = chats.current;
    thread.error = null;
    chats.busy.value = true;
    if (thread.tools) {
      // Both tool rounds take this separate path, without an effort argument.
      thread.tools = false;
      return finish(thread, question, await useTool(thread, question));
    }
    if (canStream) return streamReply(thread, question);
    ModelReply reply;
    try {
      final revision = _revision;
      final prompt = chats.prompt(question);
      final sendApproved = await prepare(prompt);
      if (!mounted ||
          sendApproved == null ||
          _revision != revision ||
          chats.current != thread ||
          ModelScope.of(context) != widget.session ||
          !sameSelection ||
          input.text != question ||
          ModalRoute.of(context)?.isCurrent != true ||
          prompt != chats.prompt(question)) {
        reply = (answer: null, error: 'denied');
      } else {
        reply = await sendApproved();
      }
    } catch (_) {
      reply = (answer: null, error: 'unavailable');
    }
    return finish(thread, question, reply);
  }

  bool get canStream =>
      choice.account == null &&
      widget.session.requestStream != null &&
      widget.session.supportsStream?.call(choice.provider, choice.model) ==
          true;

  Future<void> streamReply(_Conversation thread, String question) async {
    final revision = _revision;
    final target = choice;
    final session = widget.session;
    final level = thread.selectedEffort;
    final generation = thread.contextGeneration;
    final prompt = chats.prompt(question);
    bool valid() =>
        mounted &&
        _revision == revision &&
        widget.session == session &&
        choice == target &&
        current(thread, question) &&
        canStream &&
        thread.contextGeneration == generation &&
        session.providers.contains(target.provider) &&
        thread.selectedEffort == level &&
        (level == null || session._levels(target).contains(level));

    ApprovedStream? handle;
    try {
      if (valid()) {
        handle = await session.requestStream!(target, prompt, level);
      }
    } catch (_) {
      return finish(thread, question, (answer: null, error: 'unavailable'));
    }
    final approved = handle;
    if (approved == null || !valid() || prompt != chats.prompt(question)) {
      approved?.stop();
      return finish(thread, question, (answer: null, error: 'denied'));
    }
    final pending = ReplyDraft(question);
    // Invalidate before stopping the host. A late callback must not release
    // the busy state or replace the draft of a subsequent approved request.
    void stop() {
      if (stopReply != stop) return;
      stopReply = null;
      pending.status = '已停止 · 未完成';
      chats.busy.value = false;
      approved.stop();
    }

    final previous = thread.partial;
    thread.partial = pending;
    setState(() => stopReply = stop);
    ModelReply reply;
    try {
      reply = await approved.start((text) {
        if (stopReply != stop) return;
        if (!valid()) return stop();
        pending.answer.value = text;
      });
    } catch (_) {
      reply = (answer: null, error: 'unavailable');
    }
    if (stopReply != stop) return;
    if (!valid() || reply.error == 'stopped') return stop();
    stopReply = null;
    if (pending.answer.value.isEmpty &&
        (reply.error == 'invalid' || reply.error == 'denied')) {
      thread.partial = previous;
      return finish(thread, question, (answer: null, error: reply.error));
    }
    if (reply.error != null || reply.answer == null) {
      pending.status = '回答中断 · 未完成';
      chats.busy.value = false;
      return;
    }
    return finish(thread, question, reply, takeNext: true);
  }

  Widget followUp(_Conversation thread) {
    final target = choice;
    final stream = stopReply;
    bool active() =>
        mounted &&
        sameSelection &&
        choice == target &&
        ModelScope.of(context) == widget.session &&
        ModalRoute.isCurrentOf(context) == true &&
        chats.current == thread &&
        stopReply == stream &&
        (stream != null || !busy) &&
        !thread.continuous &&
        !thread.tools;
    return NextQuestion(
      key: ValueKey((thread, stream)),
      initial: thread.nextQuestion,
      streaming: stream != null,
      original: input,
      save: (text) {
        if (active()) thread.nextQuestion = text;
      },
      discard: () {
        if (active()) setState(() => thread.nextQuestion = '');
      },
      insert: () {
        if (!active() ||
            busy ||
            thread.draft.isNotEmpty ||
            input.text.isNotEmpty) {
          return;
        }
        thread.draft = thread.nextQuestion;
        thread.nextQuestion = '';
        refresh();
      },
    );
  }

  Future<ModelReply> useTool(_Conversation thread, String question) async {
    try {
      final answer = await runStudyRequest(
        context,
        provider: choice.provider,
        model: choice.model,
        account: choice.account,
        question: question,
        current: () => current(thread, question),
        revision: () => (_revision, widget.session._selection),
        draft: insertExcerpt,
      );
      return (answer: answer, error: answer == null ? 'stopped' : null);
    } catch (_) {
      return (answer: null, error: 'toolFailed');
    }
  }

  Future<void> finish(
    _Conversation thread,
    String question,
    ModelReply reply, {
    bool takeNext = false,
  }) async {
    var check = false;
    if (reply.answer case final text?) {
      thread.partial = null;
      thread.history.insert(0, (question: question, answer: text));
      if (!takeNext || thread.draft == question) thread.draft = '';
      // Only the live, successfully completed stream can promote a draft.
      if (takeNext && thread.draft.isEmpty && current(thread, question)) {
        if (thread.nextQuestion.trim().isNotEmpty) {
          thread.draft = thread.nextQuestion;
        }
        thread.nextQuestion = '';
        refresh();
      }
      final currentRevision = _revision;
      final generation = chats.generation;
      await chats.persist();
      check = currentRevision == _revision && generation == chats.generation;
    } else {
      thread.error = switch (reply.error) {
        'denied' => '已取消或未授权，未发送。',
        'toolFailed' => '工具请求失败。请检查网络、模型的工具支持和资料内容，草稿已保留。',
        'stopped' => '工具流程已停止，草稿已保留。已发出的请求无法撤回。',
        'invalid' => '请检查模型名和问题，移除敏感内容。',
        _ => '暂时无法获取回复，未自动重试。',
      };
    }
    chats.busy.value = false;
    if (check &&
        thread.autoCheck &&
        mounted &&
        sameSelection &&
        thread == chats.current &&
        reply.answer != null &&
        thread.history.isNotEmpty &&
        thread.history.first == (question: question, answer: reply.answer)) {
      checkTurn(thread.history.first, 0, automatic: true);
    }
  }

  late bool Function() _taskCurrent;

  bool get nativeTools => nativeAt(chats.current.selectedEffort);
  bool nativeAt(String? effort) {
    final session = widget.session;
    return choice.account == null &&
        effort == 'none' &&
        session._levels(choice).contains(effort) &&
        session.requestAgentTools != null &&
        session.supportsAgentTools?.call(
              choice.provider,
              choice.model,
              effort,
            ) ==
            true;
  }

  int _agentGrant = 0;

  Future<AgentOperation?> prepareAgent(AgentRun run, AgentPlan plan) async {
    final revision = _revision;
    final grant = ++_agentGrant;
    bool valid() =>
        mounted &&
        task == run &&
        run.nativeTools &&
        run.phase == RunPhase.planning &&
        plan.goal == run.goal &&
        plan.tools.length == run.tools.length &&
        plan.tools.toSet().containsAll(run.tools.keys) &&
        _revision == revision &&
        grant == _agentGrant &&
        _taskCurrent() &&
        ModalRoute.isCurrentOf(context) == true;
    if (!valid()) return null;
    final approved = await widget.session.requestAgentTools!(
      choice,
      plan,
      chats.current.selectedEffort,
    );
    if (approved == null || !valid()) return null;
    var used = false;
    return () async {
      if (used || !valid()) return null;
      used = true;
      final decision = await approved();
      return valid() ? decision : null;
    };
  }

  Widget active(AgentRun run) => AgentCard(
    key: ObjectKey(run),
    current: _taskCurrent,
    save: keepTask,
    run: run,
    prepareTools: run.nativeTools ? (plan) => prepareAgent(run, plan) : null,
    prepare: (text) async {
      if (run.nativeTools) return null;
      final send = await prepare(text);
      return send == null ? null : () async => (await send()).answer;
    },
    finish: () {
      if (!mounted || task != run) return;
      keepTask(done: true);
      task = null;
      if (run.answer != null) {
        completed = run;
        completedAt = chats.current.history.length + 1;
      }
      finish(chats.current, run.goal, (answer: run.answer, error: 'stopped'));
    },
  );

  @override
  Widget build(BuildContext c) {
    final config = choice;
    final showNext =
        sameSelection &&
        (stopReply != null ||
            (!busy &&
                !chats.current.tools &&
                !chats.current.continuous &&
                chats.current.nextQuestion.trim().isNotEmpty));
    final pending = task == null ? chats.current.partial : null;
    final history = task == null
        ? chats.current.history
        : [(question: task!.goal, answer: ''), ...chats.current.history];
    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 0,
        title: const FittedBox(fit: BoxFit.scaleDown, child: Text('模型对话')),
        actions: [
          IconButton(
            tooltip: '学习通助手',
            onPressed: busy ? null : () => openCx(c, query: input.text),
            icon: const Glyph(Icons.school_outlined),
          ),
          IconButton(
            tooltip: '历史对话',
            onPressed: busy ? null : showHistory,
            icon: const Glyph(Icons.history_rounded),
          ),
          IconButton(
            tooltip: '操作手机',
            icon: const Glyph(Icons.phonelink_ring_outlined),
            onPressed: busy
                ? null
                : () => Navigator.of(c).push<void>(
                    MaterialPageRoute(
                      builder: (_) => PhoneControl(
                        provider: config.provider,
                        model: config.model,
                        account: config.account,
                        draft: input.text,
                        current: () =>
                            mounted &&
                            sameSelection &&
                            choice == config &&
                            !busy,
                      ),
                    ),
                  ),
          ),
          IconButton(
            tooltip: '新对话',
            onPressed: busy ? null : () => switchChat(),
            icon: const Glyph(Icons.add_comment_outlined),
          ),
        ],
      ),
      body: SafeArea(
        key: ObjectKey(chats.current),
        child: LayoutBuilder(
          builder: (context, box) {
            final compact =
                box.maxWidth < 472 ||
                MediaQuery.textScalerOf(context).scale(1) > 1.25;
            final marker = choice == global
                ? null
                : ChatModelChip(
                    model: choice.model,
                    onChange: busy ? null : changeModel,
                    onReset: busy ? null : () => changeModel(reset: true),
                  );
            final minHeight =
                (showNext ? MediaQuery.textScalerOf(context).scale(132) : 0) +
                (marker != null && compact ? 48 : 0) +
                (chats.archive == null ? 90 : 186) +
                MediaQuery.textScalerOf(context).scale(200);
            return SingleChildScrollView(
              reverse: true,
              child: SizedBox(
                height: box.maxHeight < minHeight ? minHeight : box.maxHeight,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    vertical: 10,
                    horizontal: ((box.maxWidth - 760) / 2).clamp(
                      pageInset,
                      double.infinity,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: busy ? null : changeModel,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                ProviderMark(
                                  config.provider,
                                  _labels[config.provider]!,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    label(config),
                                    style: rowTitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Glyph(
                                  Icons.unfold_more_rounded,
                                  color: muted(c),
                                  size: 20,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        chats.warning ??
                            (chats.archive == null
                                ? '正在读取本机历史…'
                                : '已完成的问答加密保存在本机，草稿仅本次有效。'),
                        style: TextStyle(
                          color: chats.warning == null
                              ? muted(c)
                              : Theme.of(c).colorScheme.error,
                          fontSize: 13,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (chats.queueWarning != null) Text(chats.queueWarning!),
                      if (task != null)
                        const Text('本次不带入记忆。已发出的请求无法撤回。')
                      else if (chats.archive != null &&
                          !chats.current.tools &&
                          !chats.current.continuous)
                        ContextStrip(
                          input,
                          chats.current.mode,
                          chats.current.useNotes,
                          busy ? null : toggleMemory,
                          busy ? null : preview,
                        ),
                      Expanded(
                        child: ReplyList(
                          key: ObjectKey(task),
                          latest: pending == null
                              ? null
                              : PartialReply(
                                  pending,
                                  input,
                                  retry:
                                      busy ||
                                          chats.current.tools ||
                                          chats.current.continuous
                                      ? null
                                      : send,
                                ),
                          itemCount: history.length,
                          itemBuilder: (_, i) => Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const SizedBox(height: 16),
                              QuestionBubble(history[i].question),
                              if (i == 0 && task != null) active(task!),
                              if (completed != null &&
                                  completedAt == history.length - i)
                                TaskSteps(completed!),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                child: AnswerBody(
                                  history[i].answer,
                                  key: ObjectKey(history[i]),
                                ),
                              ),
                              if (!busy && history[i].answer.isNotEmpty)
                                actionsFor(history[i], i),
                            ],
                          ),
                        ),
                      ),
                      if (error != null)
                        Text(
                          error!,
                          style: TextStyle(
                            color: Theme.of(c).colorScheme.error,
                          ),
                        ),
                      if (busy && task == null) const LinearProgressIndicator(),
                      const SizedBox(height: 8),
                      if (chats.current.tools || chats.current.continuous)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: InputChip(
                            avatar: Icon(
                              chats.current.continuous
                                  ? Icons.tune
                                  : Icons.build_outlined,
                              size: 16,
                            ),
                            label: Text(
                              chats.current.continuous
                                  ? '${nativeTools ? '多轮工具 · 已选' : '连续任务 · 工具'} '
                                        '${chats.current.taskTools!.length}/${TaskTool.values.length} · 不带记忆'
                                  : '本轮工具 · 不带记忆',
                            ),
                            tooltip: chats.current.continuous
                                ? '选择本次任务可用工具'
                                : null,
                            onPressed:
                                chats.current.continuous &&
                                    !busy &&
                                    sameSelection
                                ? chooseTaskTools
                                : null,
                            onDeleted: busy
                                ? null
                                : () => setState(() {
                                    chats.current.tools = false;
                                    chats.current.taskTools = null;
                                  }),
                          ),
                        ),
                      if (marker != null && compact)
                        Align(alignment: Alignment.centerLeft, child: marker),
                      if (showNext) followUp(chats.current),
                      VoiceComposer(
                        controller: input,
                        enabled: !busy,
                        field: Row(
                          children: [
                            IconButton(
                              tooltip: '添加资料或工具',
                              onPressed: busy ? null : addStudy,
                              icon: const Icon(Icons.add_circle_outline),
                            ),
                            if (marker != null && !compact) ...[
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 144,
                                ),
                                child: marker,
                              ),
                              const SizedBox(width: 8),
                            ],
                            Expanded(
                              child: TextField(
                                key: ObjectKey(task ?? stopReply),
                                controller: task == null && stopReply == null
                                    ? input
                                    : null,
                                readOnly: busy,
                                autocorrect: false,
                                // On Android, disabling suggestions also marks
                                // ordinary text as a visible password.
                                enableIMEPersonalizedLearning: false,
                                minLines: 1,
                                maxLines: 3,
                                decoration: InputDecoration(
                                  border: InputBorder.none,
                                  isDense: true,
                                  hintText: task != null
                                      ? '连续任务中'
                                      : stopReply != null
                                      ? '正在回答…'
                                      : '输入问题',
                                ),
                              ),
                            ),
                          ],
                        ),
                        sendButton: IconButton.filled(
                          tooltip: stopReply == null ? '核对发送' : '停止生成',
                          onPressed: stopReply ?? (busy ? null : send),
                          icon: Icon(
                            stopReply == null
                                ? Icons.arrow_upward
                                : Icons.stop_rounded,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
