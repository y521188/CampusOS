import 'package:flutter/material.dart';

import '../services/agent_run.dart';
import '../services/study_math.dart';
import 'design.dart';
import 'glyph.dart';
import 'study_agent.dart';
import 'study_documents.dart';
import 'task_revision.dart';
import 'task_tools.dart';
import 'web_research.dart';

String _label(String tool) =>
    tool == 'mcp' ? '核对外部调用' : proposalLabels[tool] ?? '请你补充';

class TaskSteps extends StatelessWidget {
  const TaskSteps(this.run, {super.key});
  final AgentRun run;

  @override
  Widget build(BuildContext c) {
    final rows = run.results;
    final revisions = run.revisions;
    return ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: 12),
      shape: const Border(),
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: Theme.of(c).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Glyph(
          run.closed ? Icons.check_rounded : Icons.list_alt,
          color: accent(c),
          size: 20,
        ),
      ),
      title: Text('连续任务 · ${rows.length} 步', style: rowTitle),
      subtitle: Text(switch (run.phase) {
        RunPhase.ready => '资料已就绪，等你核对后继续',
        RunPhase.planning => '正在核对请求或等待模型回复',
        RunPhase.proposed => '等待确认 · ${_label(run.proposal!.tool)}',
        RunPhase.running => '等你选取资料',
        RunPhase.paused => '已暂停',
        _ => revisions.isEmpty ? '已结束' : '已结束 · ${revisions.length} 条补充要求',
      }),
      childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          run.tools.containsKey('mcp')
              ? '本次只允许选定的外部工具'
              : run.tools.isEmpty
              ? '本次不使用工具'
              : '本次可用工具 · ${TaskTool.names(run.tools)}',
        ),
        const SizedBox(height: 6),
        if (rows.isEmpty) const Text('还没有取得资料。每次发送前都要核对原文，可能多次计费。'),
        for (final (i, text) in revisions.indexed) ...[
          const Divider(),
          Text('补充要求 ${i + 1}', style: TextStyle(color: accent(c))),
          SelectableText(text),
        ],
        for (final (i, row) in rows.indexed) ...[
          const Divider(),
          Text(
            '资料 ${i + 1} · ${_label(row.tool)}',
            style: TextStyle(color: accent(c)),
          ),
          SelectableText(row.text),
        ],
      ],
    );
  }
}

class AgentCard extends StatefulWidget {
  const AgentCard({
    super.key,
    required this.run,
    required this.current,
    required this.prepare,
    this.prepareTools,
    this.external,
    this.save,
    required this.finish,
  });
  final AgentRun run;
  final bool Function() current;
  final Future<ModelOperation?> Function(String) prepare;
  final AgentPrepare? prepareTools;
  final Future<String?> Function(String)? external;
  final VoidCallback? save;
  final VoidCallback finish;
  @override
  State<AgentCard> createState() => _AgentCardState();
}

class _AgentCardState extends State<AgentCard>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  @override
  bool get wantKeepAlive => true;
  AgentRun get run => widget.run;
  final _links = <String, String>{};
  bool editing = false;
  String? revisionError;

  @override
  void didUpdateWidget(AgentCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.run != run) _links.clear();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && run.phase == RunPhase.ready) step();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Picking a document may hide the app. Only the reviewed local excerpt
    // can come back; another action and fresh grant are needed to send.
    if (state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      if (run.phase != RunPhase.running) pause();
    }
  }

  void pause() {
    setState(() => run.pause());
    widget.save?.call();
  }

  @override
  void dispose() {
    _links.clear();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<String?> read(Proposal p) async {
    final c = context;
    final value = p.argument;
    switch (p.tool) {
      case 'mcp':
        return widget.external?.call(value);
      case 'calculate':
        return '$value = ${calculateStudyExpression(value)}';
      case 'document':
        return pickStudyDocument(c);
      case 'ask':
        String input = '';
        return showDialog<String>(
          context: c,
          builder: (d) => AlertDialog(
            title: const Text('补充资料'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(value),
                TextField(
                  maxLength: 1200,
                  maxLines: 3,
                  autocorrect: false,
                  enableIMEPersonalizedLearning: false,
                  decoration: const InputDecoration(
                    helperText: '请勿填写密钥或个人信息',
                    helperMaxLines: 2,
                  ),
                  onChanged: (s) => input = s,
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(d),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(d, input),
                child: const Text('使用补充'),
              ),
            ],
          ),
        );
      default:
        return null;
    }
  }

  Future<void> step([Proposal? p]) async {
    if (!mounted || editing || !identical(p, run.proposal)) return;
    revisionError = null;
    final owner = run;
    final index = owner.results.length + 1;
    WebExcerpt? excerpt;
    Future<String?> execute() async {
      if (p == null) return null;
      if (p.tool != 'search' && p.tool != 'read_page') return read(p);
      final search = p.tool == 'search';
      final arg = p.argument;
      if (owner.nativeTools && !search && !_links.containsKey(arg)) return null;
      final direct = arg.startsWith('https://');
      // Match only an exact key issued by this card. Never parse a binding
      // from the model's text or from untrusted search snippets.
      excerpt = await webExcerpt(
        context,
        step: index,
        query: search ? arg : null,
        url: search ? null : (direct ? arg : _links[arg] ?? ''),
        reference: search || direct ? null : arg,
        active: () =>
            mounted &&
            owner == run &&
            owner.phase == RunPhase.running &&
            widget.current(),
      );
      return excerpt?.text;
    }

    final prepareTools = widget.prepareTools;
    if (owner.nativeTools && prepareTools == null) {
      setState(() => owner.pause(RunIssue.unavailable));
      return;
    }
    final work = p != null
        ? owner.confirm(p, execute)
        : owner.nativeTools
        ? owner.planTools(prepareTools!)
        : owner.plan(widget.prepare);
    setState(() {});
    await work;
    if (!mounted || run != owner) return;
    if (run.closed) {
      _links.clear();
      widget.finish();
    } else {
      if (run.phase != RunPhase.proposed) widget.save?.call();
      final accepted = excerpt;
      if (accepted != null &&
          run.phase == RunPhase.ready &&
          run.results.length == index &&
          run.results.last.text == accepted.text) {
        _links.addAll(accepted.links);
      }
      setState(() {});
    }
  }

  void stop() {
    _links.clear();
    run.stop();
    widget.finish();
  }

  Future<void> revise(Proposal? shown) async {
    final owner = run;
    if (editing ||
        owner.closed ||
        !identical(owner.proposal, shown) ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    if (shown == null &&
        owner.phase != RunPhase.paused &&
        owner.phase != RunPhase.ready) {
      return;
    }
    if (!widget.current()) return stop();
    // Invalidate the original proposal before opening another route.
    setState(() {
      revisionError = null;
      if (shown != null) {
        owner.pause(RunIssue.declined);
      } else if (owner.phase == RunPhase.ready) {
        owner.pause();
      }
    });
    if (owner.revisions.length >= AgentRun.maxRevisions) return;
    editing = true;
    final choice = await editTaskRevision(
      context,
      owner,
      shown == null ? null : _label(shown.tool),
    );
    editing = false;
    if (!mounted ||
        run != owner ||
        owner.phase != RunPhase.paused ||
        choice == null ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    if (choice.takeOver || !widget.current()) return stop();
    final saved = owner.revise(choice.text);
    if (owner.closed) return stop();
    if (saved) widget.save?.call();
    setState(() {
      revisionError = saved ? null : '要求未加入，请精简内容或换一种表达。';
    });
  }

  String preview(Proposal p) {
    final value = p.argument;
    if (p.tool != 'read_page' || value.startsWith('https://')) return value;
    final url = _links[value];
    return url == null
        ? '编号不可用，可手填公开网址。'
        : '资料 $value · ${Uri.parse(url).host}';
  }

  @override
  Widget build(BuildContext c) {
    super.build(c);
    final proposal = run.proposal;
    final waiting = run.phase == RunPhase.ready || run.phase == RunPhase.paused;
    final review =
        (run.nativeTools || widget.external != null) &&
        waiting &&
        run.results.isNotEmpty;
    final revisions = run.revisions;
    final full = revisions.length >= AgentRun.maxRevisions;
    final issue =
        revisionError ??
        switch (run.issue) {
          RunIssue.malformed => '未识别到有效的指令或资料，请检查格式和敏感内容。',
          RunIssue.declined => '已取消这一步。',
          RunIssue.repeated => '模型重复了已有步骤，继续可请求换一种方法。',
          RunIssue.unavailable => '上一步未完成，请检查参数和网络。',
          _ => null,
        };
    return Card(
      color: paper(c),
      margin: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TaskSteps(run),
          if (widget.external != null && review)
            Padding(
              padding: const EdgeInsets.all(16),
              child: SelectableText('工具回执 · 未核实\n${run.results.last.text}'),
            ),
          if (run.nativeTools)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('多轮工具模式', style: rowTitle.copyWith(color: accent(c))),
                  Text(
                    review
                        ? '请核对第 ${run.results.length} 步的结果。继续后还需确认发给模型的内容。'
                        : '每步由你确认，发送请求可能多次计费。',
                    style: TextStyle(color: muted(c), height: 1.5),
                  ),
                  if (review)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: SelectableText(run.results.last.text),
                    ),
                ],
              ),
            ),
          if (proposal != null || issue != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SelectableText(
                proposal == null ? issue! : preview(proposal),
              ),
            ),
          if (waiting && revisions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    full ? '补充要求已满，展开查看' : '已补充 ${revisions.length} 条要求，继续前请核对',
                    style: TextStyle(color: accent(c)),
                  ),
                  Text(
                    revisions.last,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                if (proposal != null)
                  FilledButton.tonal(
                    onPressed: () => step(proposal),
                    child: Text(_label(proposal.tool)),
                  ),
                if (waiting)
                  FilledButton.tonal(
                    onPressed: step,
                    child: Text(review ? '核对结果并继续' : '核对并继续'),
                  )
                else
                  TextButton(onPressed: pause, child: const Text('暂停')),
                if (proposal != null || (waiting && !full))
                  TextButton(
                    onPressed: () => revise(proposal),
                    child: Text(
                      proposal == null
                          ? '补充要求'
                          : full
                          ? '拒绝此步'
                          : '拒绝并调整',
                    ),
                  ),
                TextButton(
                  onPressed: stop,
                  child: Text(run.phase == RunPhase.paused ? '停止并接管' : '停止'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
