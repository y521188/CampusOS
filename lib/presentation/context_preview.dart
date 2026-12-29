import 'package:flutter/material.dart';

import '../services/study_context.dart';
import 'design.dart';
import 'glyph.dart';

typedef PlanFor = ContextPlan Function(ContextMode);
typedef ContextSelection = ({ContextMode mode, String prompt});

const _names = {
  ContextMode.standard: '默认',
  ContextMode.compact: '压缩',
  ContextMode.relevant: '检索',
};

class ContextStrip extends StatelessWidget {
  const ContextStrip(
    this.input,
    this.mode,
    this.enabled,
    this.toggle,
    this.preview, {
    super.key,
  });
  final TextEditingController input;
  final ContextMode mode;
  final bool enabled;
  final VoidCallback? toggle, preview;

  @override
  Widget build(BuildContext c) => ValueListenableBuilder(
    valueListenable: input,
    builder: (_, value, _) {
      final blocked =
          value.text.length > 8000 || privateContextQuestion(value.text);
      final active = enabled && !blocked;
      return Row(
        children: [
          Flexible(
            child: FilterChip(
              showCheckmark: false,
              avatar: Glyph(
                active ? Icons.check_rounded : Icons.psychology_outlined,
                size: 18,
                color: active ? accent(c) : muted(c),
              ),
              label: Text(
                blocked
                    ? '本轮不带记忆'
                    : mode == ContextMode.standard
                    ? '带入记忆和最近问答'
                    : '带入记忆和历史问答',
                overflow: TextOverflow.ellipsis,
              ),
              selected: active,
              onSelected: blocked || toggle == null ? null : (_) => toggle!(),
            ),
          ),
          TextButton.icon(
            icon: const Glyph(Icons.layers_outlined, size: 17),
            label: Text(
              active && mode != ContextMode.standard ? _names[mode]! : '上下文',
              semanticsLabel: active ? '上下文预览，${_names[mode]}' : '上下文预览',
            ),
            onPressed: preview,
          ),
        ],
      );
    },
  );
}

Future<ContextSelection?> previewContext(
  BuildContext c,
  String model,
  bool enabled,
  ContextMode mode,
  PlanFor plan,
) {
  var selection = mode;
  var data = plan(mode);
  Widget sheet(BuildContext c, StateSetter update) {
    final hint = data.questionPrivate
        ? '问题可能含个人信息，本轮不带记忆和历史。请先检查问题原文。'
        : data.used > data.limit
        ? '问题超过上限，请先精简。'
        : !enabled
        ? '记忆已关闭，本轮只发送问题。'
        : switch (selection) {
            ContextMode.standard => '优先带入手动记忆和最近的完整问答。',
            ContextMode.compact => '在本机优先保留近期问答，长内容只摘录原文。',
            ContextMode.relevant => '在本机检索与当前问题相关的记忆和问答。',
          };
    final canChange =
        enabled && !data.questionPrivate && data.used <= data.limit;
    final empty = data.prompt.trim().isEmpty;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(model, style: TextStyle(color: muted(c))),
        const SizedBox(height: 12),
        _Usage(data),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            for (final m in ContextMode.values)
              ChoiceChip(
                label: Text(_names[m]!),
                selected: canChange && selection == m,
                showCheckmark: true,
                onSelected: canChange
                    ? (_) => update(() {
                        selection = m;
                        data = plan(m);
                      })
                    : null,
              ),
          ],
        ),
        Text(hint, style: TextStyle(color: muted(c), height: 1.5)),
        if (data.excerpts > 0) Text('其中 ${data.excerpts} 轮只带摘录，已标记省略处。'),
        if (!empty && data.omittedNotes.isNotEmpty)
          _Omitted('记忆', data.omittedNotes),
        if (!empty && data.omittedTurns.isNotEmpty)
          _Omitted('问答', data.omittedTurns),
        if (empty)
          const Text('输入问题后可预览发送原文。')
        else
          ExpansionTile(
            title: const Text('查看发送原文'),
            tilePadding: EdgeInsets.zero,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: SelectableText(data.prompt),
              ),
            ],
          ),
      ],
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(pageInset, 12, pageInset, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(child: Text('上下文预览', style: rowTitle)),
                IconButton(
                  tooltip: '关闭',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(c),
                ),
              ],
            ),
            Flexible(child: SingleChildScrollView(child: details)),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(c, (mode: selection, prompt: data.prompt)),
              child: Text(selection == mode ? '完成' : '应用到本对话'),
            ),
          ],
        ),
      ),
    );
  }

  return showModalBottomSheet<ContextSelection>(
    context: c,
    backgroundColor: paper(c),
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(builder: sheet),
  );
}

class _Usage extends StatelessWidget {
  const _Usage(this.plan);
  final ContextPlan plan;

  @override
  Widget build(BuildContext c) {
    final over = plan.used > plan.limit;
    final text = TextStyle(color: muted(c), height: 1.5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SizedBox.square(
              dimension: 40,
              child: CircularProgressIndicator(
                value: (plan.used / plan.limit).clamp(0, 1),
                backgroundColor: line(c),
                color: over ? Theme.of(c).colorScheme.error : accent(c),
                strokeCap: StrokeCap.round,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${plan.used} / ${plan.limit}',
                    style: Theme.of(c).textTheme.titleLarge,
                  ),
                  Text('按 UTF-16 单位计算，非模型 Token 数', style: text),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        for (final (label, n) in [
          ('本次问题', plan.questionUnits),
          ('手动记忆 · ${plan.notesUsed} 条', plan.noteUnits),
          ('历史问答 · ${plan.turnsUsed} 轮', plan.historyUnits),
          ('说明和分隔符', plan.overheadUnits),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Expanded(child: Text(label)),
                Text('$n'),
              ],
            ),
          ),
      ],
    );
  }
}

class _Omitted extends StatelessWidget {
  const _Omitted(this.source, this.reasons);
  final String source;
  final Map<String, int> reasons;
  static const labels = {
    'disabled': '未开启',
    'limit': '超出范围',
    'privacy': '隐私保护',
    'duplicate': '重复',
    'budget': '长度上限',
    'irrelevant': '未匹配',
  };
  @override
  Widget build(BuildContext c) {
    final info = reasons.entries
        .map(
          (e) =>
              '${labels[e.key] ?? '其他'}（${e.value} ${source == '记忆' ? '条' : '轮'}）',
        )
        .join('、');
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text('未带入的$source · $info', style: TextStyle(color: muted(c))),
    );
  }
}
