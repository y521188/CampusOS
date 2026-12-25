import 'package:flutter/material.dart';

import '../contracts/campus.dart' show Campus, SessionHint, StudyTask;
import '../services/workspace.dart';
import 'about.dart';
import 'cx_entry.dart';
import 'design.dart';
import 'model_chat.dart';
import 'work_list.dart';

class Platforms extends StatefulWidget {
  const Platforms(this.data, {super.key});
  final Workspace data;
  @override
  State<Platforms> createState() => _PlatformsState();
}

class _PlatformsState extends State<Platforms> {
  Campus? opening;
  Future<void> open(Campus campus) async {
    final inbox = WorkScope.of(context);
    if (opening != null || inbox?.busy == true) return;
    inbox?.clear();
    setState(() => opening = campus);
    try {
      await widget.data.connect(campus);
    } finally {
      if (mounted) setState(() => opening = null);
    }
  }

  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(title: const Text('平台管理')),
    body: ListView(
      padding: const EdgeInsets.all(pageInset),
      children: [
        Text(
          '在平台官方网页完成登录。返回后可继续连接其他平台。',
          style: TextStyle(color: muted(c), height: 1.6),
        ),
        const SizedBox(height: 22),
        for (final campus in Campus.values)
          Card(
            color: paper(c),
            elevation: 0,
            margin: const EdgeInsets.only(bottom: 12),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 10,
              ),
              leading: CampusIcon(campus),
              title: Text(campus.label),
              subtitle: Text(switch (widget.data.hints[campus]) {
                SessionHint.unavailable => '暂不可用，点按重试',
                SessionHint.observed => '检测到登录迹象 · 点按查看',
                SessionHint.signIn => '需要登录 · 点按继续',
                SessionHint.unknown => '未能确认 · 点按重新查看',
                _ => '未连接',
              }),
              trailing: opening == campus
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.chevron_right),
              onTap: opening == null ? () => open(campus) : null,
            ),
          ),
        Text(
          WorkScope.of(c) == null
              ? '各平台独立保留网页登录状态。提示来自上次返回时的页面，实际状态以平台为准。'
              : '网页登录与读取作业分开进行。返回不代表已登录。需要 Android 9 或以上版本。',
          style: TextStyle(fontSize: 13, color: muted(c), height: 1.6),
        ),
        const SizedBox(height: 24),
        if (!widget.data.preview &&
            WorkScope.of(c) != null &&
            opening == null) ...[
          const WorkList(),
          const SizedBox(height: 12),
        ],
        OutlinedButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('返回对话'),
        ),
      ],
    ),
  );
}

class TasksPage extends StatefulWidget {
  const TasksPage(this.data, {super.key});
  final Workspace data;
  @override
  State<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends State<TasksPage> {
  Campus? selected;
  Future<void> details(StudyTask t) async {
    final add = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(t.title, style: Theme.of(c).textTheme.headlineSmall),
              Text(
                '${t.campus.label} · ${t.course} · ${deadline(t)}',
                style: TextStyle(color: muted(c)),
              ),
              const SizedBox(height: 24),
              Text(switch (t.id) {
                'scope' => '示例要求：列出项目的交付物与范围边界。',
                'read' => '示例要求：阅读短文，找出支持观点的原句。',
                _ => '示例要求：整理实验步骤、结果与分析。',
              }),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('带到对话'),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && add == true) Navigator.pop(context, t);
  }

  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(
      title: Text(widget.data.preview ? '作业中心 · 演示' : '作业中心'),
      actions: [
        if (!widget.data.preview)
          TextButton.icon(
            onPressed: () => openCx(c),
            icon: const Icon(Icons.school_outlined),
            label: const Text('学习通助手'),
          ),
      ],
    ),
    body: !widget.data.preview
        ? WorkScope.of(c) == null
              ? const Center(child: Text('暂未同步作业'))
              : ListView(
                  padding: const EdgeInsets.all(pageInset),
                  children: const [WorkList()],
                )
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Wrap(
                spacing: 6,
                children: [
                  for (final campus in <Campus?>[null, ...Campus.values])
                    ChoiceChip(
                      showCheckmark: false,
                      label: Text(campus?.label ?? '全部'),
                      selected: campus == selected,
                      onSelected: (_) => setState(() => selected = campus),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              for (final task in widget.data.tasks.where(
                (t) => selected == null || selected == t.campus,
              ))
                Card(
                  color: paper(c),
                  elevation: 0,
                  child: TaskRow(task, () => details(task)),
                ),
            ],
          ),
  );
}

class WeekPage extends StatelessWidget {
  const WeekPage(this.data, {super.key});
  final Workspace data;
  @override
  Widget build(BuildContext c) {
    final now = DateTime.now();
    final monday = DateTime(now.year, now.month, now.day - now.weekday + 1);
    return Scaffold(
      appBar: AppBar(title: Text(data.preview ? '课程表 · 演示' : '课程表')),
      body: !data.preview
          ? const Center(child: Text('暂未连接课表'))
          : ListView(
              padding: const EdgeInsets.all(pageInset),
              children: [
                Text(
                  '本周  ·  ${monday.year} 年 ${monday.month} 月',
                  style: TextStyle(color: muted(c)),
                ),
                const SizedBox(height: 14),
                for (int i = 0; i < 7; i++)
                  Card(
                    elevation: 0,
                    color: i + 1 == now.weekday
                        ? accent(c).withValues(alpha: .12)
                        : paper(c),
                    child: ListTile(
                      trailing: i + 1 == now.weekday
                          ? DecoratedBox(
                              decoration: BoxDecoration(
                                color: accent(c),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                child: Text(
                                  '今天',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: dark(c)
                                        ? Colors.black
                                        : Colors.white,
                                  ),
                                ),
                              ),
                            )
                          : null,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      leading: Text(
                        '周${"一二三四五六日"[i]}\n${DateTime(monday.year, monday.month, monday.day + i).day}',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: accent(c),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      title: Text(
                        data.week
                                .where((e) => e.day == i + 1)
                                .map((e) => '${e.time}     ${e.name}')
                                .firstOrNull ??
                            '无课',
                        style: TextStyle(
                          fontSize: 16,
                          color: data.week.any((e) => e.day == i + 1)
                              ? ink(c)
                              : muted(c),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class Preferences extends StatelessWidget {
  const Preferences(this.mode, {super.key});
  final ValueNotifier<ThemeMode> mode;
  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(title: const Text('设置')),
    body: ListView(
      padding: const EdgeInsets.all(pageInset),
      children: [
        const Text('主题风格', style: rowTitle),
        const SizedBox(height: 12),
        SegmentedButton<CampusStyle>(
          segments: const [
            ButtonSegment(value: CampusStyle.simple, label: Text('简约')),
            ButtonSegment(value: CampusStyle.glass, label: Text('轻玻璃')),
          ],
          selected: {StyleScope.of(c).value},
          onSelectionChanged: (selection) =>
              StyleScope.of(c).value = selection.single,
        ),
        const SizedBox(height: 24),
        const Text('明暗模式', style: rowTitle),
        const SizedBox(height: 12),
        ValueListenableBuilder(
          valueListenable: mode,
          builder: (context, value, child) => SegmentedButton<ThemeMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: ThemeMode.system, label: Text('跟随系统')),
              ButtonSegment(value: ThemeMode.light, label: Text('浅色')),
              ButtonSegment(value: ThemeMode.dark, label: Text('黑色')),
            ],
            selected: {value},
            onSelectionChanged: (selection) => mode.value = selection.first,
          ),
        ),
        const SizedBox(height: 24),
        if (ModelScope.of(c) case final session?)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('模型服务'),
            leading: const Icon(Icons.tune),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push<void>(
              c,
              MaterialPageRoute(builder: (_) => ModelSettings(session)),
            ),
          ),
        const AboutEntry(),
        Text('对话和演示记录仅保留在本次运行中。', style: TextStyle(color: muted(c))),
      ],
    ),
  );
}
