import 'package:flutter/material.dart';

import '../contracts/campus.dart' show Campus, SessionHint, StudyTask;
import '../services/workspace.dart';
import 'about.dart';
import 'cx_entry.dart';
import 'design.dart';
import 'glyph.dart';
import 'model_chat.dart';
import 'work_list.dart';

EdgeInsets _insets(BuildContext c) => EdgeInsets.symmetric(
  horizontal: ((MediaQuery.sizeOf(c).width - 660) / 2).clamp(
    pageInset,
    double.infinity,
  ),
  vertical: pageInset,
);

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
      padding: _insets(c),
      children: [
        Text(
          '连接学习平台',
          style: Theme.of(c).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          '在平台官方网页完成登录。返回后可继续连接其他平台。',
          style: TextStyle(color: muted(c), height: 1.6),
        ),
        const SizedBox(height: 22),
        for (final campus in Campus.values)
          Card(
            color: paper(c),
            elevation: 0,
            margin: const EdgeInsets.only(bottom: 10),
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
                  : const Glyph(Icons.chevron_right_rounded, size: 19),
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
            icon: const Glyph(Icons.school_outlined),
            label: const Text('学习通助手'),
          ),
      ],
    ),
    body: !widget.data.preview
        ? WorkScope.of(c) == null
              ? const Center(child: Text('暂未同步作业'))
              : ListView(
                  padding: _insets(c),
                  children: [
                    if (WorkScope.of(c)?.source == null) ...[
                      const SizedBox(height: 32),
                      Glyph(
                        Icons.assignment_outlined,
                        size: 36,
                        color: accent(c),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        '查看平台待办',
                        style: rowTitle,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '打开作业列表后返回，仅显示当前页的作业。',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: muted(c)),
                      ),
                      const SizedBox(height: 24),
                    ],
                    const WorkList(),
                  ],
                )
        : ListView(
            padding: _insets(c),
            children: [
              Wrap(
                spacing: 6,
                children: [
                  for (final campus in <Campus?>[null, ...Campus.values])
                    ChoiceChip(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 7),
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
                  margin: const EdgeInsets.only(bottom: 10),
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
    final sunday = DateTime(monday.year, monday.month, monday.day + 6);
    return Scaffold(
      appBar: AppBar(title: Text(data.preview ? '课程表 · 演示' : '课程表')),
      body: !data.preview
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Glyph(
                    Icons.calendar_month_outlined,
                    size: 36,
                    color: accent(c),
                  ),
                  const SizedBox(height: 16),
                  const Text('暂未连接课表', style: rowTitle),
                ],
              ),
            )
          : ListView(
              padding: _insets(c),
              children: [
                Text(
                  '本周  ${monday.month}/${monday.day} – ${sunday.month}/${sunday.day}',
                  style: Theme.of(c).textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 18),
                Card(
                  margin: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (int i = 0; i < 7; i++) ...[
                        if (i > 0) const Divider(height: 1, indent: 16),
                        day(
                          c,
                          DateTime(monday.year, monday.month, monday.day + i),
                          i + 1 == now.weekday,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget day(BuildContext c, DateTime date, bool today) {
    final lessons = data.week.where((e) => e.day == date.weekday);
    return ListTile(
      minTileHeight: 72,
      tileColor: today ? Theme.of(c).colorScheme.secondaryContainer : null,
      leading: SizedBox(
        width: 42,
        child: Text(
          '周${"一二三四五六日"[date.weekday - 1]}\n${date.day}',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: today ? accent(c) : muted(c),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      title: lessons.isEmpty
          ? Text(
              '无课',
              style: TextStyle(color: muted(c), fontWeight: FontWeight.normal),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final lesson in lessons)
                  Wrap(
                    spacing: 12,
                    children: [
                      Text(
                        lesson.time,
                        style: TextStyle(
                          color: accent(c),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(lesson.name),
                    ],
                  ),
              ],
            ),
      trailing: today
          ? Text(
              '今天',
              style: TextStyle(color: accent(c), fontWeight: FontWeight.w600),
            )
          : null,
    );
  }
}

class Preferences extends StatelessWidget {
  const Preferences(this.mode, {super.key});
  final ValueNotifier<ThemeMode> mode;
  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(title: const Text('设置')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: options(c),
      ),
    ),
  );

  Widget options(BuildContext c) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text('主题风格', style: rowTitle),
        const SizedBox(height: 12),
        SegmentedButton<CampusStyle>(
          showSelectedIcon: false,
          segments: [
            for (final style in CampusStyle.values)
              ButtonSegment(value: style, label: _StyleSample(style)),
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
        const Text('服务与应用', style: rowTitle),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(
              children: [
                if (ModelScope.of(c) case final session?)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('模型服务'),
                    leading: const Glyph(Icons.tune),
                    trailing: const Glyph(
                      Icons.chevron_right_rounded,
                      size: 19,
                    ),
                    onTap: () => Navigator.push<void>(
                      c,
                      MaterialPageRoute(builder: (_) => ModelSettings(session)),
                    ),
                  ),
                const AboutEntry(),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '演示记录仅在本次运行中保留。模型问答可在本机加密保存。',
          style: TextStyle(color: muted(c), fontSize: 13),
        ),
      ],
    );
  }
}

class _StyleSample extends StatelessWidget {
  const _StyleSample(this.style);
  final CampusStyle style;

  @override
  Widget build(BuildContext c) {
    Widget sample(Alignment align, double width, Color color) => Align(
      alignment: align,
      child: Container(
        width: width,
        height: 9,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(5),
        ),
      ),
    );
    final tinted = style == CampusStyle.glass;
    final tint = tinted ? const Color(0xff6447cf) : const Color(0xff215bd7);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            constraints: const BoxConstraints(maxWidth: 116),
            height: 65,
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: paper(c),
              border: Border.all(color: line(c)),
              gradient: tinted
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color.alphaBlend(tint.withValues(alpha: .32), paper(c)),
                        paper(c),
                      ],
                    )
                  : null,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Icon(Icons.menu_rounded, size: 14, color: muted(c)),
                ),
                const Spacer(),
                sample(Alignment.centerRight, 46, tint),
                const SizedBox(height: 5),
                sample(Alignment.centerLeft, 66, line(c)),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(tinted ? '轻玻璃' : '简约'),
        ],
      ),
    );
  }
}
