import 'package:flutter/material.dart';

import 'glyph.dart';

class ChatModelTile extends StatelessWidget {
  const ChatModelTile(this.label, this.onTap, {super.key});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Glyph(Icons.unfold_more_rounded),
    title: const Text('切换模型'),
    subtitle: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    trailing: const Glyph(Icons.chevron_right_rounded, size: 20),
    onTap: onTap,
  );
}

class ChatModelChip extends StatelessWidget {
  const ChatModelChip({
    required this.model,
    required this.onChange,
    required this.onReset,
    super.key,
  });

  final String model;
  final VoidCallback? onChange;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) => InputChip(
    tooltip: '切换模型 · $model',
    label: Text(model, maxLines: 1, overflow: TextOverflow.ellipsis),
    labelPadding: const EdgeInsets.only(left: 6),
    deleteIcon: const Icon(Icons.close_rounded, size: 16),
    deleteButtonTooltipMessage: '恢复默认模型',
    onPressed: onChange,
    onDeleted: onReset,
  );
}

Future<bool?> confirmCarry(
  BuildContext context,
  String target,
) => showDialog<bool>(
  context: context,
  builder: (c) => AlertDialog(
    scrollable: true,
    title: const Text('要带上这份草稿吗？'),
    content: Text('切换到 $target\n\n原草稿会保留。复制时会新建对话，不会覆盖已有草稿或自动发送。历史和记忆不随草稿复制。'),
    actions: [
      TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
      TextButton(
        onPressed: () => Navigator.pop(c, false),
        child: const Text('只切换模型'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(c, true),
        child: const Text('复制到新对话'),
      ),
    ],
  ),
);
