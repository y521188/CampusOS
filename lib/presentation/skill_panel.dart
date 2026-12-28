import 'package:flutter/material.dart';

import '../services/agent_run.dart';
import '../services/manual_skill.dart';
import '../services/prompt_library.dart';
import 'agent_card.dart';
import 'design.dart';
import 'mcp_panel.dart';
import 'prompt_picker.dart';
import 'study_documents.dart';
import 'task_tools.dart';

typedef SkillPrepare = Future<ModelOperation?> Function(String);
const sampleSkill =
    '---\nname: budget\ndescription: 核对预算和余额\nallowed-tools: calculate ask\n---\n按输入列出各项开销，核对合计和剩余预算。输入为 \$ARGUMENTS';

class SkillPanel extends StatefulWidget {
  const SkillPanel({
    super.key,
    required this.current,
    required this.prepare,
    this.library,
  });
  final bool Function() current;
  final SkillPrepare prepare;
  final PromptLibrary Function()? library;
  @override
  State<SkillPanel> createState() => _SkillPanelState();
}

class _SkillPanelState extends State<SkillPanel> {
  final source = TextEditingController(), args = TextEditingController();
  ManualSkill? skill;
  final selected = <TaskTool>{};
  String? notice;
  AgentRun? run;
  bool pending = false;
  bool get active => mounted && widget.current();
  bool get visible => active && ModalRoute.isCurrentOf(context) == true;
  @override
  void dispose() {
    run?.stop();
    source.dispose();
    args.dispose();
    super.dispose();
  }

  void review() {
    if (!visible || pending) return;
    setState(() {
      selected.clear();
      notice = null;
      try {
        skill = ManualSkill.parse(source.text);
      } on FormatException {
        notice = '请检查技能名称、说明和正文。只支持简单的 SKILL.md，请去掉脚本字段、链接或敏感信息。';
      }
    });
  }

  Future<void> loadSource(bool saved) async {
    if (!visible || pending) return;
    setState(() {
      pending = true;
      notice = null;
    });
    try {
      final text = saved
          ? await pickPrompt(context, widget.library!(), () => active, 1600)
          : await pickStudyDocument(context);
      if (visible && text != null) source.text = text;
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  Future<void> save() async {
    if (!visible || pending) return;
    final store = widget.library!();
    setState(() => pending = true);
    try {
      await store.load();
      if (!visible) return;
      await store.create(skill!.name, source.text.replaceAll('\r\n', '\n'));
      if (visible) notice = '已保存到本机常用指令，可在那里编辑或删除。';
    } catch (_) {
      if (visible) notice = '保存失败，请检查名称长度、重名或本机存储。';
    } finally {
      store.close();
      if (mounted) setState(() => pending = false);
    }
  }

  void start() {
    if (!visible || pending) return;
    try {
      final r = skill!.start(
        args.text,
        TaskTool.catalogue(selected),
        () => active,
      );
      setState(() {
        run = r;
        notice = null;
      });
    } on FormatException {
      setState(() => notice = '请填写技能参数，精简内容并去掉敏感信息。');
    }
  }

  @override
  Widget build(BuildContext c) {
    final item = skill, r = run;
    final enabled = !pending && active;
    final choices = [
      for (final t in TaskTool.values)
        if (item != null &&
            item.requested.containsAll(TaskTool.catalogue({t}).keys))
          t,
    ];
    String? preview;
    if (item != null) {
      try {
        preview = item.preview(args.text);
      } on FormatException {
        preview = null;
      }
    }
    return Scaffold(
      appBar: AppBar(title: const Text('工具与技能')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!active)
                const Text('对话已切换，请返回重新进入。')
              else if (r != null) ...[
                Text(item!.name, style: Theme.of(c).textTheme.titleLarge),
                SelectableText(r.goal),
                if (!r.closed)
                  AgentCard(
                    key: ObjectKey(r),
                    run: r,
                    current: () => active,
                    prepare: (prompt) async {
                      if (!visible) return null;
                      final op = await widget.prepare(prompt);
                      return op == null || !visible
                          ? null
                          : () async => visible ? await op() : null;
                    },
                    finish: () {
                      if (mounted) setState(() {});
                    },
                  )
                else ...[
                  TaskSteps(r),
                  SelectableText(r.answer ?? '已停止，未完成的结果不会加入对话。'),
                  if (r.answer != null)
                    FilledButton(
                      onPressed: () {
                        if (visible) Navigator.pop(c, r.answer);
                      },
                      child: const Text('把结果加入草稿'),
                    ),
                  TextButton(
                    onPressed: () => setState(() => run = null),
                    child: const Text('返回技能'),
                  ),
                ],
              ] else if (item == null) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.hub_outlined),
                  title: const Text('连接外部工具'),
                  subtitle: const Text('MCP · 每次调用都需核对'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: !enabled
                      ? null
                      : () {
                          if (!visible) return;
                          Navigator.push<void>(
                            c,
                            MaterialPageRoute(
                              builder: (_) => McpPanel(
                                current: widget.current,
                                prepare: widget.prepare,
                              ),
                            ),
                          );
                        },
                ),
                const Divider(height: 32),
                Text('导入技能', style: Theme.of(c).textTheme.titleLarge),
                const SizedBox(height: 8),
                const Text('选取 SKILL.md 正文或粘贴到下方。导入只在本机预览，技能不能运行脚本或自行取得权限。'),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.file_open_outlined),
                      onPressed: enabled ? () => loadSource(false) : null,
                      label: const Text('选择文件'),
                    ),
                    if (widget.library != null)
                      OutlinedButton(
                        onPressed: enabled ? () => loadSource(true) : null,
                        child: const Text('从常用指令选取'),
                      ),
                    TextButton(
                      onPressed: enabled
                          ? () {
                              source.text = sampleSkill;
                            }
                          : null,
                      child: const Text('载入预算示例'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: source,
                  enabled: enabled,
                  minLines: 6,
                  maxLines: 12,
                  maxLength: 1600,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  decoration: const InputDecoration(
                    labelText: '技能原文',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                FilledButton(
                  onPressed: enabled ? review : null,
                  child: const Text('预览技能'),
                ),
                const SizedBox(height: 12),
                const Text(
                  '头部填写 name 和 description。可选的 allowed-tools 支持 calculate、ask、document，以及配对的 search 和 read_page。用 \$ARGUMENTS 代入参数。',
                ),
              ] else ...[
                Text(item.name, style: Theme.of(c).textTheme.titleLarge),
                Text(item.description, style: TextStyle(color: accent(c))),
                const SizedBox(height: 18),
                TextField(
                  controller: args,
                  onChanged: (_) => setState(() => notice = null),
                  enabled: enabled,
                  maxLength: 1200,
                  minLines: 1,
                  maxLines: 4,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  decoration: const InputDecoration(
                    labelText: '本次参数',
                    hintText: '按技能要求填写',
                    border: OutlineInputBorder(),
                  ),
                ),
                Text(choices.isEmpty ? '本次不使用工具' : '允许使用的工具', style: rowTitle),
                for (final t in choices)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(t.label),
                    value: selected.contains(t),
                    onChanged: enabled
                        ? (v) => setState(() {
                            if (v == true) {
                              selected.add(t);
                            } else {
                              selected.remove(t);
                            }
                          })
                        : null,
                  ),
                const Divider(),
                Text('任务预览', style: rowTitle),
                SelectableText(preview ?? item.body),
                const SizedBox(height: 12),
                const Text('不带入旧对话。每次发给模型前都要核对，可能多次计费。退出本页结束本次运行。'),
                FilledButton(
                  onPressed: enabled && preview != null ? start : null,
                  child: const Text('核对并运行'),
                ),
                if (widget.library != null)
                  TextButton(
                    onPressed: enabled ? save : null,
                    child: const Text('将原文保存到常用指令'),
                  ),
                TextButton(
                  onPressed: enabled
                      ? () => setState(() {
                          skill = null;
                          notice = null;
                          args.clear();
                        })
                      : null,
                  child: const Text('修改原文'),
                ),
              ],
              if (notice != null)
                Text(notice!, style: TextStyle(color: accent(c))),
            ],
          ),
        ),
      ),
    );
  }
}
