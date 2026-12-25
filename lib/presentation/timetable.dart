import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design.dart';
import 'period_settings.dart';

const columns = ['课程名称', '教师', '教室', '星期', '开始节次', '结束节次', '开始周', '结束周', '单双周'];
const days = '一二三四五六日';
const sources = ['手动添加', 'Excel 导入', '学习通'];
const bridge = MethodChannel('org.campusos/week');

class Course {
  final String name, teacher, room;
  final int day, start, end, source;
  final Set<int> weeks;
  Course(this.name, this.teacher, this.room, this.day, this.start, this.end, this.weeks, this.source) {
    if (name.isEmpty ||
        [name, teacher, room].any((s) => s.length > 80 || s.contains('\n')) ||
        day < 1 ||
        day > 7 ||
        start < 1 ||
        start > end ||
        end > maxPeriods ||
        weeks.isEmpty ||
        weeks.any((w) => w < 1 || w > 32) ||
        source < 0 ||
        source > 2) {
      throw const FormatException();
    }
  }
  String get key => jsonEncode([name, teacher, room, day, start, end]);
  List get data => [name, teacher, room, day, start, end, weeks.toList(), source];
  String get info =>
      '周${days[day - 1]}  $start–$end 节  ·  第 ${weeks.last - weeks.first + 1 == weeks.length && weeks.length > 1 ? "${weeks.first}–${weeks.last}" : weeks.join("、")} 周';
  bool clashes(Course b) => day == b.day && start <= b.end && b.start <= end && weeks.intersection(b.weeks).isNotEmpty;
  factory Course.row(List r) => Course(r[0], r[1], r[2], r[3], r[4], r[5], Set<int>.from(r[6]), r[7]);
  factory Course.input(List<String> a, int source) {
    int n(int i) => int.parse(a[i].replaceFirst(RegExp(r'\.0+$'), ''));
    final lo = n(6), hi = n(7);
    final parity = ['全周', '单周', '双周'].indexOf(a[8].isEmpty ? '全周' : a[8]);
    if (lo < 1 || hi > 32 || parity < 0) throw const FormatException();
    return Course(a[0], a[1], a[2], n(3), n(4), n(5), {
      for (int w = lo; w <= hi; w++)
        if (parity == 0 || w % 2 == parity % 2) w,
    }, source);
  }
}

List<Course> spreadsheet(List raw) {
  List<String> strings(List r) => r.map((e) => e.toString().trim()).toList();
  final head = strings(raw.first);
  final indexes = columns.map((s) => head.indexOf(s)).toList();
  if (indexes.take(8).contains(-1) || head.toSet().length != head.length) throw const FormatException();
  return raw.skip(1).map((row) {
    final values = strings(row);
    return Course.input([for (final i in indexes) i < 0 || i >= values.length ? '' : values[i]], 1);
  }).toList();
}

DateTime monday(DateTime d) => DateTime.utc(d.year, d.month, d.day + 1 - d.weekday);
String date(DateTime d) => '${d.month}/${d.day}';

class Timetable extends StatefulWidget {
  const Timetable({super.key});
  @override
  State<Timetable> createState() => _TimetableState();
}

class _TimetableState extends State<Timetable> {
  List<Course> courses = [];
  PeriodPlan plan = const PeriodPlan();
  int lastSlot(List<Course> list) => list.fold<int>(1, (n, c) => c.end > n ? c.end : n);
  DateTime first = monday(DateTime.now());
  int week = 1;
  int get current => monday(DateTime.now()).difference(first).inDays ~/ 7 + 1;
  bool busy = true, failed = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final s = await bridge.invokeMethod<String>('load');
      if (s != null) {
        final a = jsonDecode(s);
        first = DateTime.fromMillisecondsSinceEpoch(a[0], isUtc: true);
        courses = [for (final r in a[1]) Course.row(r)];
        plan = (a.length > 2 ? PeriodPlan.read(a[2]) : const PeriodPlan()).include(lastSlot(courses));
        week = current.clamp(1, 32);
      }
      failed = false;
    } catch (_) {
      failed = true;
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> configure() async {
    final next = await Navigator.push<PeriodPlan>(
      context,
      MaterialPageRoute(builder: (_) => PeriodSettings(plan, lastSlot(courses))),
    );
    if (mounted && next != null) await save(courses, first, next);
  }

  Future<void> save(List<Course> list, DateTime term, [PeriodPlan? settings]) async {
    final next = (settings ?? plan).include(lastSlot(list));
    final s = jsonEncode([term.millisecondsSinceEpoch, list.map((c) => c.data).toList(), next.data]);
    if (await bridge.invokeMethod<bool>('save', s) != true) throw const FormatException();
    if (!mounted) return;
    setState(() {
      if (term != first || courses.isEmpty) {
        first = term;
        week = current.clamp(1, 32);
      }
      courses = list;
      plan = next;
    });
  }

  Future<void> run(Future<void> Function() task, String error) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await task();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<DateTime?> pick(DateTime d) async {
    final result = await showDatePicker(
      context: context,
      initialDate: d,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: '选择开学第一周内任意一天',
      cancelText: '取消',
      confirmText: '确定',
    );
    return result == null ? null : monday(result);
  }

  Future<void> add(int source) async {
    var term = first;
    List<Course> incoming;
    if (source == 0) {
      final item = await showDialog<Course>(context: context, builder: (_) => const CourseForm());
      if (item == null) return;
      incoming = [item];
    } else if (source == 1) {
      final raw = await bridge.invokeListMethod('excel');
      if (raw == null) return;
      incoming = spreadsheet(raw);
    } else {
      final raw = await bridge.invokeMethod<String>('chaoxing');
      if (raw == null) return;
      final a = jsonDecode(raw);
      term = monday(DateTime.fromMillisecondsSinceEpoch(a[0], isUtc: true).add(const Duration(hours: 8)));
      final byKey = <String, Course>{};
      for (final r in a[1]) {
        final item = Course.row([
          ...r.take(6),
          [r[6]],
          2,
        ]);
        byKey.putIfAbsent(item.key, () => item).weeks.addAll(item.weeks);
      }
      incoming = byKey.values.toList();
    }
    if (!mounted) return;
    if (incoming.isEmpty) throw const FormatException();
    final kept = courses.where((c) => source != 2 || c.source != 2).toList();
    final old = courses.length - kept.length;
    final fresh = <Course>[];
    final conflicts = <Course>{};
    for (final c in incoming) {
      for (final other in kept) {
        if (c.key == other.key) c.weeks.removeAll(other.weeks);
      }
      if (c.weeks.isEmpty) continue;
      if (kept.any(c.clashes)) conflicts.add(c);
      fresh.add(c);
      kept.add(c);
    }
    if (fresh.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('课程已存在')));
      return;
    }
    final requiredSlots = lastSlot(kept);
    Widget preview(BuildContext ctx, StateSetter update) {
      final rows = ListView(
        shrinkWrap: true,
        children: [
          TextButton(
            onPressed: source == 2
                ? null
                : () async {
                    final d = await pick(term);
                    if (ctx.mounted && d != null) update(() => term = d);
                  },
            child: Text('第一周 · ${term.year}/${date(term)}${source == 2 ? "" : "  修改"}'),
          ),
          if (requiredSlots > plan.count) Text('确认后每天节数将从 ${plan.count} 节增加到 $requiredSlots 节。'),
          if (old > 0) Text('替换原有 $old 条学习通安排，保留其他课程。'),
          if (term != first && courses.isNotEmpty) Text('全表开学日期将变更，已有课程按周次一起移动。', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
          if (incoming.length != fresh.length) Text('已跳过 ${incoming.length - fresh.length} 条重复安排'),
          for (final c in fresh)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(c.name),
              subtitle: Text('${c.teacher} ${c.room}\n${c.info}'),
              trailing: conflicts.contains(c) ? const Icon(Icons.warning_amber, color: Colors.orange, semanticLabel: '时间冲突') : null,
            ),
          if (conflicts.isNotEmpty) Text('有 ${conflicts.length} 条时间冲突，确认后将同时保留。'),
        ],
      );
      return AlertDialog(
        title: Text('确认加入 ${fresh.length} 条安排'),
        content: SizedBox(width: 380, child: rows),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('确认加入')),
        ],
      );
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(builder: preview),
    );
    if (ok == true && mounted) await save(kept, term);
  }

  Widget options() => SurfacePanel(
    Column(
      children: [
        for (final i in [2, 1, 0])
          ListTile(
            leading: Icon([Icons.edit_outlined, Icons.table_chart_outlined, Icons.school_outlined][i], color: accent(context)),
            title: Text(i == 2 ? '从学习通读取' : sources[i]),
            subtitle: Text(['填写课程、节次和周次', '选择 .xlsx 文件，首行依次填写\n${columns.join("、")}。星期用 1–7，单双周填全周、单周或双周。', '先在平台管理中登录，核对账号后读取'][i]),
            trailing: const Icon(Icons.chevron_right),
            onTap: busy
                ? null
                : () {
                    if (courses.isNotEmpty) Navigator.pop(context);
                    run(() => add(i), ['保存失败，请重试', '请检查 .xlsx 表头和内容，每行一条，最多 500 条，不含公式。', '未能获取完整课表，请检查学习通登录状态与学校排课。'][i]);
                  },
          ),
      ],
    ),
    radius: panelRadius,
  );

  Future<void> details(Course c) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(c.name),
        content: SingleChildScrollView(child: Text('${c.teacher}  ${c.room}\n${c.info}\n${sources[c.source]}')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('移除全部周次')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
    if (mounted && remove == true) await save([...courses]..remove(c), first);
  }

  Widget grid(List<Course> items, DateTime start) {
    final h = plan.height;
    final gutter = SizedBox(width: plan.width);
    final border = BorderSide(color: line(context));
    Widget label(String text, TextStyle style) => Flexible(
      child: Text(text, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, maxLines: 4, style: style),
    );
    Widget cell(Course c) {
      final color = [accent(context), Colors.teal, Colors.deepOrange, Colors.indigo, Colors.pink][c.name.hashCode % 5];
      final card = Container(
        margin: const EdgeInsets.all(1.5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Color.lerp(paper(context), color, dark(context) ? .3 : .14),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            label(c.name, const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            if (c.end > c.start && c.room.isNotEmpty) label(c.room, const TextStyle(fontSize: 11)),
          ],
        ),
      );
      return Positioned(
        top: (c.start - 1) * h,
        height: (c.end - c.start + 1) * h,
        left: 0,
        right: 0,
        child: InkWell(onTap: busy ? null : () => run(() => details(c), '保存失败，请重试'), child: card),
      );
    }

    Widget day(int d) {
      final lanes = <List<Course>>[];
      for (final c in items.where((c) => c.day == d)) {
        final free = lanes.where((l) => l.last.end < c.start).firstOrNull;
        if (free == null) {
          lanes.add([c]);
        } else {
          free.add(c);
        }
      }
      return Expanded(
        child: Row(
          children: [for (final lane in lanes) Expanded(child: Stack(children: lane.map(cell).toList()))],
        ),
      );
    }

    Widget header(int i) {
      final today = week == current && DateTime.now().weekday == i + 1;
      final style = TextStyle(fontWeight: FontWeight.w600, color: today ? accent(context) : muted(context));
      final title = '周${days[i]}\n${start.add(Duration(days: i)).day}';
      return Expanded(
        child: Text(title, textAlign: TextAlign.center, style: style),
      );
    }

    final lines = Table(
      columnWidths: {0: FixedColumnWidth(plan.width)},
      border: TableBorder(horizontalInside: border, verticalInside: border, top: border),
      children: [
        for (int n = 1; n <= plan.count; n++)
          TableRow(
            children: [
              plan.number(context, n),
              ...List.filled(7, const SizedBox()),
            ],
          ),
      ],
    );
    final blocks = Row(children: [gutter, for (int d = 1; d <= 7; d++) day(d)]);
    final body = Stack(
      children: [
        lines,
        Positioned.fill(child: blocks),
      ],
    );
    final panel = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 10),
        Row(children: [gutter, ...List.generate(7, header)]),
        if (items.isEmpty) const Text('本周暂无课程'),
        const SizedBox(height: 8),
        Flexible(child: SingleChildScrollView(child: body)),
        const SizedBox(height: 6),
      ],
    );
    return Padding(
      padding: const EdgeInsets.all(6),
      child: SurfacePanel(panel, radius: panelRadius),
    );
  }

  @override
  Widget build(BuildContext context) {
    final start = first.add(Duration(days: (week - 1) * 7));
    final items = courses.where((c) => c.weeks.contains(week)).toList()..sort((a, b) => a.start.compareTo(b.start));
    void go(int n) => setState(() => week = n.clamp(1, 32));
    void menu() => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => SafeArea(child: SingleChildScrollView(child: options())),
    );
    Widget body() {
      if (failed) {
        return Center(
          child: TextButton(onPressed: busy ? null : load, child: const Text('暂未连接课表')),
        );
      }
      if (courses.isEmpty) {
        return ListView(
          padding: const EdgeInsets.all(pageInset),
          children: [
            const SizedBox(height: 36),
            Icon(Icons.calendar_month_outlined, size: 52, color: accent(context)),
            const SizedBox(height: 16),
            Text('添加你的第一门课', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              '课表仅保存在这台设备上',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted(context)),
            ),
            const SizedBox(height: 32),
            options(),
          ],
        );
      }
      final bar = Row(
        children: [
          IconButton(onPressed: week == 1 ? null : () => go(week - 1), icon: const Icon(Icons.chevron_left)),
          Expanded(
            child: Text(
              '第 $week 周   ${date(start)} – ${date(start.add(const Duration(days: 6)))}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (current >= 1 && current <= 32) TextButton(onPressed: () => go(current), child: Text(week == current ? '本周' : '回本周')),
          IconButton(onPressed: week == 32 ? null : () => go(week + 1), icon: const Icon(Icons.chevron_right)),
        ],
      );
      return GestureDetector(
        onHorizontalDragEnd: (e) {
          if (e.primaryVelocity!.abs() > 100) go(week - e.primaryVelocity!.sign.toInt());
        },
        child: Column(
          children: [
            bar,
            Flexible(child: grid(items, start)),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('课程表'),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune_rounded),
            tooltip: '作息设置',
            onPressed: busy || failed ? null : () => run(configure, '作息保存失败，请重试'),
          ),
          if (courses.isNotEmpty) IconButton(icon: const Icon(Icons.add), tooltip: '添加课程', onPressed: busy ? null : menu),
        ],
      ),
      body: SafeArea(child: body()),
    );
  }
}

class CourseForm extends StatefulWidget {
  const CourseForm({super.key});
  @override
  State<CourseForm> createState() => _CourseFormState();
}

class _CourseFormState extends State<CourseForm> {
  final values = ['', '', '', '1', '1', '2', '1', '16', '全周'];
  bool invalid = false;
  Widget field(int i) => TextFormField(
    initialValue: values[i],
    keyboardType: i >= 3 ? TextInputType.number : TextInputType.text,
    decoration: InputDecoration(
      labelText:
          columns[i] +
          (i == 1 || i == 2
              ? '（选填）'
              : i == 3
              ? '（1–7）'
              : ''),
    ),
    onChanged: (s) => values[i] = s.trim(),
  );
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('手动添加'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < 4; i++) field(i),
          for (final i in [4, 6])
            Row(
              children: [
                Expanded(child: field(i)),
                const SizedBox(width: 14),
                Expanded(child: field(i + 1)),
              ],
            ),
          Wrap(
            spacing: 6,
            children: [
              for (final s in ['全周', '单周', '双周'])
                ChoiceChip(
                  label: Text(s),
                  showCheckmark: false,
                  selected: values[8] == s,
                  onSelected: (_) => setState(() => values[8] = s),
                ),
            ],
          ),
          if (invalid) Text('请填写课程名称，检查星期、节次（1–20）和周次（1–32）', style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
      FilledButton(
        onPressed: () {
          try {
            Navigator.pop(context, Course.input(values, 0));
          } on FormatException {
            setState(() => invalid = true);
          }
        },
        child: const Text('预览'),
      ),
    ],
  );
}
