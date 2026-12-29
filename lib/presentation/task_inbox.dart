import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../services/task_queue.dart';
import 'design.dart';
import 'effort_picker.dart';
import 'glyph.dart';
import 'task_tools.dart';

Future<QueuedTask?> showTaskInbox(
  BuildContext context,
  TaskQueue queue,
  String model,
  String chat,
  List<QueuedTask> initial,
  bool Function() current,
) => showModalBottomSheet<QueuedTask>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _Inbox(queue, model, chat, initial, current),
);

class _Inbox extends StatefulWidget {
  const _Inbox(this.queue, this.model, this.chat, this.rows, this.current);
  final TaskQueue queue;
  final String model, chat;
  final List<QueuedTask> rows;
  final bool Function() current;
  @override
  State<_Inbox> createState() => _InboxState();
}

class _InboxState extends State<_Inbox> {
  late final rows = [...widget.rows];
  final expanded = <String>{};
  bool saving = false, failed = false;
  bool get active => !saving && current;
  bool get current =>
      mounted &&
      !failed &&
      widget.current() &&
      ModalRoute.isCurrentOf(context) == true;

  bool matches(List<QueuedTask> latest) => current && listEquals(rows, latest);

  Future<void> choose(QueuedTask row) async {
    if (!active) return;
    setState(() => saving = true);
    try {
      final latest = await widget.queue.load();
      if (mounted && matches(latest) && latest.contains(row)) {
        Navigator.pop(context, row);
        return;
      }
    } catch (_) {
      // Do not return a cached task if storage is unavailable.
    }
    if (mounted) {
      setState(() {
        failed = true;
        saving = false;
      });
    }
  }

  Future<void> remove([QueuedTask? entry]) async {
    if (!active) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(entry == null ? '清空任务队列？' : '删除任务？'),
        scrollable: true,
        content: Text(
          entry?.goal ?? '将删除当前模型和账号下所有对话的 ${rows.length} 个待办任务。已完成的问答会保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (yes != true || !active) return;
    setState(() => saving = true);
    try {
      // The store also checks this revision atomically at write time.
      final latest = await widget.queue.load();
      if (!matches(latest)) throw StateError('Stale queue');
      if (entry == null) {
        await widget.queue.clear();
        rows.clear();
      } else {
        await widget.queue.remove(entry);
        rows.remove(entry);
      }
    } catch (_) {
      failed = true;
    }
    if (mounted) setState(() => saving = false);
  }

  @override
  Widget build(BuildContext c) => SafeArea(
    top: false,
    child: ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      children: [
        Row(
          children: [
            Expanded(
              child: Text('任务队列', style: Theme.of(c).textTheme.titleLarge),
            ),
            if (rows.isNotEmpty)
              TextButton(
                onPressed: active ? () => remove() : null,
                child: const Text('清空'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          widget.model,
          style: rowTitle.copyWith(color: accent(c)),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 6),
        Text(
          '仅在本机加密保存。恢复后回到原对话，核对后再继续。',
          style: TextStyle(color: muted(c), height: 1.5),
        ),
        const SizedBox(height: 12),
        if (saving) const LinearProgressIndicator(),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 36),
            child: Column(
              children: [
                Glyph(Icons.list_alt, color: accent(c), size: 36),
                const SizedBox(height: 12),
                const Text('暂无待继续的任务', style: rowTitle),
              ],
            ),
          ),
        if (failed || !widget.current())
          const Text('队列或账号已变化，请重新打开。')
        else
          for (final row in rows)
            ExpansionTile(
              key: ValueKey(row.id),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: line(c)),
              ),
              collapsedShape: Border(bottom: BorderSide(color: line(c))),
              tilePadding: const EdgeInsets.symmetric(horizontal: 12),
              childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              onExpansionChanged: (open) => setState(() {
                if (open) {
                  expanded.add(row.id);
                } else {
                  expanded.remove(row.id);
                }
              }),
              title: Text(
                row.goal,
                maxLines: expanded.contains(row.id) ? null : 2,
                overflow: expanded.contains(row.id)
                    ? null
                    : TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '已暂停 · ${row.chat == widget.chat ? "当前对话" : "其他对话"} · ${row.results.length} 步',
              ),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${row.nativeTools ? "多轮工具" : "连续任务"} · 推理强度${effortLabels[row.effort] ?? "默认"}',
                ),
                const SizedBox(height: 4),
                Text('可用工具 · ${TaskTool.names(row.tools)}'),
                const SizedBox(height: 4),
                for (final text in row.revisions)
                  SelectableText('补充要求 · $text'),
                for (final (i, result) in row.results.indexed) ...[
                  const Divider(),
                  SelectableText('资料 ${i + 1} · ${result.text}'),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  children: [
                    FilledButton(
                      onPressed: active ? () => choose(row) : null,
                      child: const Text('恢复到对话'),
                    ),
                    TextButton(
                      onPressed: active ? () => remove(row) : null,
                      child: const Text('删除'),
                    ),
                  ],
                ),
              ],
            ),
      ],
    ),
  );
}
