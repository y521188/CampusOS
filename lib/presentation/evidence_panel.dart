import 'package:flutter/material.dart';

import '../services/evidence_check.dart';
import '../services/parallel_run.dart';
import 'parallel_panel.dart';

/// A separate, read-only check. It never rewrites the original turn or
/// changes task status. No model call is made before native confirmation.
class EvidencePanel extends StatefulWidget {
  const EvidencePanel(
    this.host,
    this.question,
    this.answer,
    this.sources, {
    super.key,
    this.automatic = false,
    this.inline = false,
  });
  final WorkerRoute host;
  final String question, answer;
  final List<CheckSource> sources;
  final bool automatic, inline;

  @override
  State<EvidencePanel> createState() => _CheckState();
}

class _CheckState extends WorkerPanel<EvidencePanel> {
  @override
  WorkerRoute get host => widget.host;
  final extra = TextEditingController();
  late final request = WorkerRequest(valid, refresh);
  EvidenceCheck? plan;
  bool invalid = false;

  @override
  void retire() => request.stop(silent: true);

  @override
  void initState() {
    super.initState();
    prepare();
    if (widget.automatic) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (valid() && request.phase == WorkerPhase.ready) ask();
      });
    }
  }

  void prepare() {
    invalid = false;
    try {
      plan = EvidenceCheck(widget.question, widget.answer, [
        ...widget.sources,
        if (extra.text.trim().isNotEmpty) (label: '手动补充', text: extra.text),
      ]);
    } on FormatException {
      plan = null;
    }
  }

  @override
  void dispose() {
    extra.dispose();
    super.dispose();
  }

  void ask() {
    final check = plan;
    if (!valid() || check == null || request.active) return;
    FocusScope.of(context).unfocus();
    try {
      request.launch(check.prompt(), host.approve);
    } on FormatException {
      setState(() => invalid = true);
    }
  }

  Widget result(EvidenceCheck check, String answer) {
    final List<CheckedClaim> rows;
    try {
      rows = check.read(answer);
    } on FormatException {
      return const Text('核验回复缺项或格式不完整，未采纳模型判断。');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final row in rows)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(switch (row.match) {
                    SourceMatch.agrees => '模型判断与引文一致',
                    SourceMatch.conflicts => '模型发现矛盾',
                    SourceMatch.unknown => '未核实',
                  }, style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 6),
                  SelectableText(row.claim),
                  if (row.source case final id?) ...[
                    const Divider(),
                    Text('资料 $id · ${check.sources[id - 1].label}'),
                    SelectableText('“${row.quote}”'),
                  ],
                  const SizedBox(height: 8),
                  Text('模型意见 · ${row.reason}'),
                ],
              ),
            ),
          ),
      ],
    );
  }

  List<Widget> body() => [
    const Text('只比对本次提供的文字。模型意见可能有误，不能证明真实操作已完成。每次模型核验都需确认，可能收费。'),
    if (widget.sources.isEmpty)
      TextField(
        controller: extra,
        readOnly: request.active,
        maxLines: 3,
        minLines: 1,
        maxLength: 3000,
        decoration: const InputDecoration(labelText: '核对资料（可选）'),
        onChanged: (_) {
          request.stop(silent: true);
          setState(prepare);
        },
      ),
    if (plan case final check?) ...[
      const SizedBox(height: 14),
      Text('本机比对', style: Theme.of(context).textTheme.titleMedium),
      if (check.sources.isEmpty)
        const Text('缺少核对资料，只能检查逻辑，结论保持未核实。')
      else if (check.gaps.isEmpty)
        const Text('没有发现缺失的数字或引文，仍需核对语义。')
      else
        SelectableText('未在资料中找到　${check.gaps.join('、')}'),
      if (check.truncated) const Text('已截取，核验范围仅限下方摘录。'),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text(
          '核验范围 · ${check.claims.length} 条 · ${check.sources.length} 份资料',
        ),
        children: [
          for (final item in [
            check.question,
            ...check.claims,
            for (final s in check.sources) '${s.label}\n${s.text}',
          ])
            Align(alignment: Alignment.centerLeft, child: SelectableText(item)),
        ],
      ),
      if (request.answer case final text?) result(check, text),
      if (invalid) const Text('可用篇幅不足或内容不适合发送，请缩短资料。'),
      if (request.phase == WorkerPhase.failed) const Text('未获得核验回复，原回答保留。'),
      if (request.phase == WorkerPhase.declined) const Text('已取消本次核验。'),
      if (request.active)
        TextButton(onPressed: () => request.stop(), child: const Text('停止核验'))
      else
        FilledButton.tonal(onPressed: ask, child: const Text('请模型核验')),
    ] else
      const Text('资料过长或含有敏感信息，无法送交核验。'),
  ];

  @override
  Widget build(BuildContext context) => widget.inline
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Divider(height: 28),
            Text('核验汇总', style: Theme.of(context).textTheme.titleMedium),
            if (valid()) ...body() else const Text('已停止核验。'),
          ],
        )
      : page('核验回答', body());
}
