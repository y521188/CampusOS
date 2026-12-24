import 'package:flutter/material.dart';

import 'design.dart';

typedef ModelChoice = ({String provider, String model, String? account});
typedef ModelReply = ({String? answer, String? error});

/// Only the trusted host can issue a one-use operation after showing
/// provider, model and the exact question. Cancellation returns null.
/// Without an installed adapter the app omits both entries.
typedef ApprovedSend = Future<ModelReply> Function();

class ModelSession {
  ModelSession(Iterable<String> ids, this.requestApproval)
    : providers = List.unmodifiable(ids.where(_labels.containsKey).toSet());
  final List<String> providers;
  final Future<ApprovedSend?> Function(ModelChoice, String) requestApproval;
  ModelChoice? selected;
}

class ModelScope extends InheritedWidget {
  const ModelScope({required this.session, required super.child, super.key});
  final ModelSession session;
  static ModelSession? of(BuildContext c) {
    final value = c.dependOnInheritedWidgetOfExactType<ModelScope>()?.session;
    return value == null || value.providers.isEmpty ? null : value;
  }

  @override
  bool updateShouldNotify(ModelScope old) => session != old.session;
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
  const ModelSettings(this.session, {super.key});
  final ModelSession session;
  @override
  State<ModelSettings> createState() => _ModelSettingsState();
}

class _ModelSettingsState extends State<ModelSettings> {
  late final current = widget.session.selected;
  late String provider = current?.provider ?? widget.session.providers.first;
  late final model = TextEditingController(text: current?.model);
  late final account = TextEditingController(text: current?.account);
  final form = GlobalKey<FormState>();

  @override
  void dispose() {
    account.dispose();
    model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(title: const Text('模型服务')),
    body: Form(
      key: form,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(pageInset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                initialValue: provider,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '服务商'),
                items: [
                  for (final id in widget.session.providers)
                    DropdownMenuItem(value: id, child: Text(_labels[id] ?? id)),
                ],
                onChanged: (id) {
                  if (id == null || id == provider) return;
                  setState(() {
                    provider = id;
                    model.clear();
                    account.clear();
                  });
                },
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: model,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: '模型名',
                  helperText: '填写服务商提供的模型 ID，勿填密钥',
                ),
                validator: (value) {
                  final id = value?.trim() ?? '';
                  final shape = provider == 'gemini'
                      ? RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}$')
                      : RegExp(r'^[a-zA-Z0-9@][a-zA-Z0-9._:/@-]{0,159}$');
                  return !shape.hasMatch(id) || id.startsWith('sk-')
                      ? '请检查模型名'
                      : null;
                },
              ),
              if (provider == 'cloudflare')
                TextFormField(
                  controller: account,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Cloudflare 账号编号',
                  ),
                  validator: (v) =>
                      RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(v?.trim() ?? '')
                      ? null
                      : '请输入 32 位十六进制账号编号',
                ),
              const SizedBox(height: 24),
              Text(
                '配置仅在本次运行有效。每次发送前核对原文并输入密钥，可能产生服务费用。',
                style: TextStyle(color: muted(c), height: 1.6),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  if (!form.currentState!.validate()) return;
                  widget.session.selected = (
                    provider: provider,
                    model: model.text.trim(),
                    account: provider == 'cloudflare'
                        ? account.text.trim()
                        : null,
                  );
                  Navigator.pop(c);
                },
                child: const Text('使用此模型'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<void> modelChat(BuildContext c, ModelSession session) async {
  if (session.selected == null) {
    await Navigator.push<void>(
      c,
      MaterialPageRoute(builder: (_) => ModelSettings(session)),
    );
  }
  if (!c.mounted || ModelScope.of(c) != session || session.selected == null) {
    return;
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
  late final choice = widget.session.selected!;
  final input = TextEditingController();
  final history = <({String question, String answer})>[];
  bool busy = false;
  String? error;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> send() async {
    final question = input.text;
    if (busy || question.trim().isEmpty) return;
    if (ModelScope.of(context) != widget.session ||
        widget.session.selected != choice ||
        !widget.session.providers.contains(choice.provider)) {
      setState(() => error = '模型设置已更改，请重新进入对话。');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    ModelReply reply;
    try {
      final sendApproved = await widget.session.requestApproval(
        choice,
        question,
      );
      if (!mounted) return;
      if (sendApproved == null ||
          ModelScope.of(context) != widget.session ||
          widget.session.selected != choice ||
          input.text != question ||
          ModalRoute.of(context)?.isCurrent != true) {
        reply = (answer: null, error: 'denied');
      } else {
        reply = await sendApproved();
      }
    } catch (_) {
      reply = (answer: null, error: 'unavailable');
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      if (reply.answer case final text?) {
        history.insert(0, (question: question, answer: text));
        input.clear();
      } else {
        error = switch (reply.error) {
          'denied' => '已取消或未授权，未发送。',
          'invalid' => '请检查模型名和问题，移除敏感内容。',
          _ => '暂时无法获取回复，未自动重试。',
        };
      }
    });
  }

  @override
  Widget build(BuildContext c) {
    final config = choice;
    return Scaffold(
      appBar: AppBar(title: const Text('模型对话')),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final minHeight = 90 + MediaQuery.textScalerOf(context).scale(180);
            return SingleChildScrollView(
              reverse: true,
              child: SizedBox(
                height: box.maxHeight < minHeight ? minHeight : box.maxHeight,
                child: Padding(
                  padding: const EdgeInsets.all(pageInset),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${_labels[config.provider] ?? config.provider} · ${config.model}',
                        style: rowTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '仅发送本次输入，不含作业和历史。退出此页清空对话。',
                        style: TextStyle(color: muted(c)),
                      ),
                      Expanded(
                        child: ListView.builder(
                          reverse: true,
                          itemCount: history.length,
                          itemBuilder: (_, i) => Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const SizedBox(height: 16),
                              Text(
                                history[i].question,
                                textAlign: TextAlign.end,
                                style: TextStyle(color: accent(c)),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                child: SelectableText(
                                  history[i].answer,
                                  style: const TextStyle(height: 1.55),
                                ),
                              ),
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
                      if (busy) const LinearProgressIndicator(),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: input,
                              readOnly: busy,
                              autocorrect: false,
                              enableSuggestions: false,
                              enableIMEPersonalizedLearning: false,
                              minLines: 1,
                              maxLines: 3,
                              decoration: const InputDecoration(
                                hintText: '输入要发给模型的问题',
                              ),
                            ),
                          ),
                          IconButton.filled(
                            tooltip: '核对发送',
                            onPressed: busy ? null : send,
                            icon: const Icon(Icons.arrow_upward),
                          ),
                        ],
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
