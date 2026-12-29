import 'package:flutter/material.dart';

import 'glyph.dart';

const effortLabels = {
  'none': '关闭',
  'low': '低',
  'medium': '中',
  'high': '高',
  'max': '最高',
  'xhigh': '超高',
};

class EffortTile extends StatelessWidget {
  const EffortTile({
    super.key,
    required this.model,
    required this.level,
    required this.tools,
    required this.onTap,
  });

  final String model;
  final String? level;
  final bool tools;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Glyph(Icons.psychology_outlined),
    title: const Text('推理强度'),
    subtitle: Text(
      tools ? '本轮工具不使用推理设置' : model,
      maxLines: tools ? null : 1,
      overflow: tools ? null : TextOverflow.ellipsis,
    ),
    trailing: tools
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                effortLabels[level] ?? '默认',
                style: TextStyle(color: Theme.of(context).colorScheme.primary),
              ),
              const SizedBox(width: 4),
              const Glyph(Icons.chevron_right_rounded, size: 20),
            ],
          ),
    enabled: !tools,
    onTap: tools ? null : onTap,
  );
}

Future<String?> pickEffort(
  BuildContext context,
  List<String> levels,
  String? selected,
) => showDialog<String>(
  context: context,
  builder: (c) => AlertDialog(
    title: const Text('推理强度'),
    scrollable: true,
    contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RadioGroup<String>(
          groupValue: selected ?? 'default',
          onChanged: (value) => Navigator.pop(c, value),
          child: Column(
            children: [
              for (final value in ['default', ...levels])
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  title: Text(effortLabels[value] ?? '默认'),
                  value: value,
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Text(
            '仅影响当前对话，重启后恢复默认。强度越高，通常耗时越长，费用也可能增加。',
            style: Theme.of(c).textTheme.bodySmall,
          ),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
    ],
  ),
);
