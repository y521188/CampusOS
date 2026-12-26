import 'package:flutter/material.dart';

enum TaskTool {
  web('联网搜索和网页阅读', '搜索与阅读一起开启或关闭', {
    'search': '检索公开资料，参数为关键词',
    'read_page': '追读已核对的搜索摘要。只填方括号内的资料编号，如 1.2，勿猜网址。也可由用户手填公开 HTTPS 地址',
  }),
  document('读取文档', '由你选择本机文件和摘录', {'document': '由用户选择文档并摘录，参数为要查的内容'}),
  calculate('计算', '在本机计算数学表达式', {'calculate': '精确计算，参数只用数字、小数点、括号和 +-*/^'}),
  ask('向你提问', '允许 AI 请你补充信息', {'ask': '请用户补充条件，参数为一个问题，不得索要私密信息'});

  const TaskTool(this.label, this.detail, this._entries);
  final String label, detail;
  final Map<String, String> _entries;

  static const defaults = {web, document, calculate, ask};

  // Both protocols use the same catalogue. Keep the prompt order stable
  // even if a group was deselected and then reselected.
  static Map<String, String> catalogue(Set<TaskTool> selected) => {
    for (final tool in values)
      if (selected.contains(tool)) ...tool._entries,
  };

  static String names(Map<String, String> installed) => [
    for (final tool in values)
      if (tool._entries.keys.every(installed.containsKey)) tool.label,
  ].join('、');
}

Future<Set<TaskTool>?> pickTaskTools(
  BuildContext context,
  Set<TaskTool> initial,
) {
  final selected = {...initial};
  return showModalBottomSheet<Set<TaskTool>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(
      builder: (c, update) => SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('本次任务可用工具', style: Theme.of(c).textTheme.titleLarge),
                    const SizedBox(height: 6),
                    const Text('至少选一项。开始后范围固定，逐步核对。'),
                    const SizedBox(height: 8),
                    for (final tool in TaskTool.values)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(tool.label),
                        subtitle: Text(tool.detail),
                        value: selected.contains(tool),
                        onChanged: (on) => update(() {
                          if (on == true) {
                            selected.add(tool);
                          } else {
                            selected.remove(tool);
                          }
                        }),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: () => update(() {
                    selected
                      ..clear()
                      ..addAll(TaskTool.defaults);
                  }),
                  child: const Text('恢复默认'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(c),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: selected.isEmpty
                      ? null
                      : () => Navigator.pop(
                          c,
                          Set<TaskTool>.unmodifiable(selected),
                        ),
                  child: const Text('确定'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
