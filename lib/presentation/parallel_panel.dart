import 'package:flutter/material.dart';

import '../services/parallel_run.dart';

typedef WorkerRoute = ({
  String label,
  bool Function() bound,
  bool Function(BuildContext) attached,
  WorkerApproval approve,
});

/// Route visibility and lifecycle are independent of the model selection.
/// ModelConsent uses an Android AlertDialog, not a Flutter route. It may
/// make the app inactive while this route stays current. The host returns
/// the permit after focus returns. A different Flutter route or a hidden
/// app must still retire all pending and active requests.
abstract class WorkerPanel<T extends StatefulWidget> extends State<T> {
  WorkerRoute get host;
  void retire();
  bool expired = false;
  late final AppLifecycleListener listener;

  bool valid() =>
      mounted &&
      !expired &&
      host.bound() &&
      ModalRoute.isCurrentOf(context) == true;

  void refresh() {
    if (valid()) setState(() {});
  }

  void expire() {
    if (!mounted || expired) return;
    expired = true;
    retire();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void initState() {
    super.initState();
    listener = AppLifecycleListener(
      onHide: expire,
      onPause: expire,
      onDetach: expire,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!host.attached(context) || !valid()) expire();
  }

  @override
  void deactivate() {
    expire();
    super.deactivate();
  }

  @override
  void dispose() {
    listener.dispose();
    retire();
    super.dispose();
  }

  Widget page(String title, List<Widget> items) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!valid())
              const Text('已停止。请回到当前对话重新打开。')
            else ...[
              Text(host.label, style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 8),
              ...items,
            ],
          ],
        ),
      ),
    ),
  );
}

class ParallelPanel extends StatefulWidget {
  const ParallelPanel(this.host, this.draft, {super.key, this.review});
  final Widget Function(ParallelRun)? review;
  final WorkerRoute host;
  final String draft;
  @override
  State<ParallelPanel> createState() => _ParallelState();
}

class _ParallelState extends WorkerPanel<ParallelPanel> {
  @override
  WorkerRoute get host => widget.host;
  late final goal = TextEditingController(text: widget.draft);
  final jobs = List.generate(3, (_) => TextEditingController());
  late final split = WorkerRequest(valid, refresh);
  ParallelRun? group;
  String? error;

  @override
  void retire() {
    split.stop(silent: true);
    group?.close();
  }

  @override
  void dispose() {
    goal.dispose();
    for (final job in jobs) {
      job.dispose();
    }
    super.dispose();
  }

  void suggest() {
    if (!valid() || split.active) return;
    FocusScope.of(context).unfocus();
    try {
      error = null;
      split.launch(ParallelRun.splitPrompt(goal.text), host.approve);
    } on FormatException {
      setState(() => error = '请填写简短目标，移除敏感内容和链接。');
    }
  }

  void launch() {
    if (!valid() || split.active || group != null) return;
    FocusScope.of(context).unfocus();
    try {
      final tasks = jobs
          .map((j) => j.text.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      final next = ParallelRun(goal.text, tasks, valid, refresh);
      setState(() {
        group = next;
        error = null;
      });
      next.start(host.approve);
    } on FormatException {
      setState(() => error = '请检查目标和分工。填写 2 至 3 项不同的短句，移除敏感内容和链接。');
    }
  }

  Future<void> summarize() async {
    if (!valid()) return;
    try {
      error = null;
      await group!.summarize(host.approve);
    } on FormatException {
      if (valid()) setState(() => error = '结果包含敏感内容或超出可发送范围，未汇总。');
    }
  }

  static String status(WorkerPhase phase) => switch (phase) {
    WorkerPhase.ready => '待核对',
    WorkerPhase.confirming => '等待确认',
    WorkerPhase.running => '正在分析',
    WorkerPhase.declined => '已取消',
    WorkerPhase.failed => '未获得结果',
    WorkerPhase.stopped => '已停止',
    WorkerPhase.done => '已完成',
  };

  List<Widget> compose() {
    final plans = ParallelRun.proposedTasks(split.answer ?? '');
    return [
      TextField(
        controller: goal,
        maxLength: 1600,
        minLines: 1,
        maxLines: 4,
        readOnly: split.active,
        onChanged: (_) {
          if (split.answer != null) split.stop();
        },
        decoration: const InputDecoration(labelText: '共同目标'),
      ),
      if (split.active)
        TextButton(onPressed: () => split.stop(), child: const Text('停止拆分'))
      else
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: suggest,
            icon: const Icon(Icons.auto_awesome_outlined),
            label: const Text('请模型建议分工'),
          ),
        ),
      if (plans != null)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(plans.join('\n')),
                TextButton(
                  onPressed: () {
                    for (var i = 0; i < jobs.length; i++) {
                      jobs[i].text = i < plans.length ? plans[i] : '';
                    }
                    split.stop();
                  },
                  child: const Text('用建议替换下方分工'),
                ),
              ],
            ),
          ),
        )
      else if (split.phase == WorkerPhase.done ||
          split.phase == WorkerPhase.failed)
        const Text('未获得可用分工，请手动填写。'),
      for (final (i, job) in jobs.indexed)
        TextField(
          controller: job,
          maxLength: 512,
          readOnly: split.active,
          decoration: InputDecoration(
            labelText: i == 2 ? '分工 3（可选）' : '分工 ${i + 1}',
          ),
        ),
      FilledButton(
        onPressed: split.active ? null : launch,
        child: const Text('逐项确认并开始'),
      ),
    ];
  }

  Widget jobCard(ParallelRun run, int i) {
    final phase = run.phase(i);
    final active =
        phase == WorkerPhase.running || phase == WorkerPhase.confirming;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '分工 ${i + 1} · ${status(phase)}',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            const SizedBox(height: 4),
            Text(run.tasks[i], style: Theme.of(context).textTheme.titleSmall),
            if (run.answer(i) case final answer?) ...[
              const SizedBox(height: 8),
              SelectableText(answer),
            ] else if (active)
              TextButton(
                onPressed: () => run.stop(i),
                child: const Text('停止此项'),
              )
            else
              TextButton(
                onPressed: run.asking || run.summarizing
                    ? null
                    : () => run.start(host.approve, index: i),
                child: Text(phase == WorkerPhase.ready ? '核对并开始' : '重试此项'),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> progress(ParallelRun run) => [
    Text(run.goal, style: Theme.of(context).textTheme.titleMedium),
    const SizedBox(height: 8),
    for (var i = 0; i < run.tasks.length; i++) jobCard(run, i),
    if (run.summarizing)
      TextButton(onPressed: run.stopSummary, child: const Text('停止汇总'))
    else if (run.summary case final text?) ...[
      const SizedBox(height: 16),
      Text('汇总', style: Theme.of(context).textTheme.titleMedium),
      SelectableText(text),
      if (widget.review case final review?) review(run),
    ] else ...[
      if (run.summaryPhase == WorkerPhase.failed) const Text('汇总未完成，可再次核对。'),
      FilledButton.tonal(
        onPressed: run.canSummarize ? summarize : null,
        child: const Text('汇总已完成的结果'),
      ),
    ],
  ];

  @override
  Widget build(BuildContext context) => page('并行任务', [
    const Text('每项只收到目标和自己的分工。拆分、分工和汇总逐次确认，可能分别计费。离开本页会停止并清空，已发出的请求无法撤回。'),
    const SizedBox(height: 16),
    if (group case final run?) ...progress(run) else ...compose(),
    if (error case final message?)
      Text(
        message,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
  ]);
}
