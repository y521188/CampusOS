import 'package:flutter/material.dart';

import '../services/agent_run.dart';
import '../services/study_math.dart';
import 'design.dart';
import 'study_agent.dart';
import 'study_documents.dart';
import 'web_research.dart';

const agentTools = {
  'search': '检索公开资料，参数为关键词',
  'read_page': '阅读一个公开网页，参数为 HTTPS 地址',
  'document': '由用户选择文档并摘录，参数为要查的内容',
  'calculate': '精确计算，参数只用数字、小数点、括号和 +-*/^',
  'ask': '请用户补充条件，参数为一个问题，不得索要私密信息',
};

String _label(String tool) => proposalLabels[tool] ?? '请你补充';

class TaskSteps extends StatelessWidget {
  const TaskSteps(this.run, {super.key});
  final AgentRun run;

  @override
  Widget build(BuildContext c) {
    final rows = run.results;
    return ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: 12),
      shape: const Border(),
      leading: Icon(
        run.closed ? Icons.check_circle_outline : Icons.route_outlined,
        color: accent(c),
        size: 20,
      ),
      title: Text('连续任务 · ${rows.length} 步', style: rowTitle),
      subtitle: Text(switch (run.phase) {
        RunPhase.ready => '资料已就绪，等你核对后继续',
        RunPhase.planning => '正在核对请求或等待模型回复',
        RunPhase.proposed => '等待确认 · ${_label(run.proposal!.tool)}',
        RunPhase.running => '等你选取资料',
        RunPhase.paused => '已暂停',
        _ => '已结束',
      }),
      childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (rows.isEmpty) const Text('还没有取得资料。每次发送前都要核对原文，可能多次计费。'),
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
    required this.prepare,
    required this.finish,
  });
  final AgentRun run;
  final Future<ModelOperation?> Function(String) prepare;
  final VoidCallback finish;
  @override
  State<AgentCard> createState() => _AgentCardState();
}

class _AgentCardState extends State<AgentCard>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  @override
  bool get wantKeepAlive => true;
  AgentRun get run => widget.run;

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
      if (run.phase != RunPhase.running) setState(() => run.pause());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<String?> read(Proposal p) async {
    final c = context;
    final value = p.argument;
    switch (p.tool) {
      case 'calculate':
        return '$value = ${calculateStudyExpression(value)}';
      case 'document':
        return pickStudyDocument(c);
      case 'read_page':
        if (Uri.tryParse(value)?.scheme != 'https') return null;
        return webResearch(c, url: value);
      case 'search':
        return webResearch(c, query: value);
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
    final work = p == null
        ? run.plan(widget.prepare)
        : run.confirm(p, () => read(p));
    setState(() {});
    await work;
    if (!mounted) return;
    if (run.closed) {
      widget.finish();
    } else {
      setState(() {});
    }
  }

  void stop() {
    run.stop();
    widget.finish();
  }

  @override
  Widget build(BuildContext c) {
    super.build(c);
    final proposal = run.proposal;
    final waiting = run.phase == RunPhase.ready || run.phase == RunPhase.paused;
    final issue = switch (run.issue) {
      RunIssue.malformed => '未识别到有效的指令或资料，请检查格式和敏感内容。',
      RunIssue.declined => '已取消这一步。',
      RunIssue.repeated => '模型重复了已有步骤，继续可请求换一种方法。',
      RunIssue.unavailable => '上一步未完成，请检查参数和网络。',
      _ => null,
    };
    return Card.filled(
      margin: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TaskSteps(run),
          if (proposal != null || issue != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SelectableText(proposal?.argument ?? issue!),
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
                    child: const Text('核对并继续'),
                  )
                else
                  TextButton(
                    onPressed: () => setState(() => run.pause()),
                    child: const Text('暂停'),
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
