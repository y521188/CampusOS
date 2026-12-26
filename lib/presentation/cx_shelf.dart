import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design.dart';

typedef _Work = ({String course, String title, DateTime? due});

/// Local to this route. Never attach a collection to a conversation.
class CxShelf extends StatefulWidget {
  const CxShelf({
    super.key,
    required this.openSheet,
    required this.navigate,
    this.query = '',
  });
  final Future<void> Function(BuildContext, String) openSheet;
  final Future<void> Function(BuildContext) navigate;
  final String query;
  @override
  State<CxShelf> createState() => _CxShelfState();
}

class _CxShelfState extends State<CxShelf> {
  static const channel = MethodChannel('org.campusos/portal');
  final filter = TextEditingController();
  final courses = <String>{};
  final tasks = <_Work>{};
  String? scope, notice;
  int revision = 0, pages = 0;
  bool busy = false, partial = false;
  late bool listCourses =
      widget.query.contains('课程') && !widget.query.contains('作业');
  late String when = widget.query.contains('今天')
      ? '今天'
      : widget.query.contains('明天')
      ? '明天'
      : widget.query.contains('本周')
      ? '本周'
      : '全部';

  @override
  void dispose() {
    revision++;
    filter.dispose();
    super.dispose();
  }

  void clear() {
    revision++;
    courses.clear();
    tasks.clear();
    filter.clear();
    scope = null;
    partial = busy = false;
    pages = 0;
    notice = null;
  }

  String label(Object? v, {bool optional = false}) {
    if (v is! String ||
        v.length > 120 ||
        (!optional && v.trim().isEmpty) ||
        RegExp(
          r'https?:|@|cookie|token|bearer|密码|学号|姓名|账号|身份证|密钥|sk-|\d{8}|\p{Cf}|[\x00-\x1f]',
          unicode: true,
          caseSensitive: false,
        ).hasMatch(v)) {
      throw const FormatException();
    }
    return v.trim();
  }

  DateTime? date(Object? value) {
    if (value is! List || value.length != 6 || !value.every((v) => v is int)) {
      return null;
    }
    final t = DateTime.utc(
      value[0],
      value[1],
      value[2],
      value[3],
      value[4],
      value[5],
    );
    if (t.year < 2000 ||
        t.year > 2100 ||
        t.year != value[0] ||
        t.month != value[1] ||
        t.day != value[2] ||
        t.hour != value[3] ||
        t.minute != value[4] ||
        t.second != value[5]) {
      return null;
    }
    return t.subtract(const Duration(hours: 8));
  }

  bool get active => mounted && ModalRoute.isCurrentOf(context) == true;

  Future<void> read(String mode, {bool replace = false}) async {
    if (busy || !active) return;
    FocusScope.of(context).unfocus();
    final id = ++revision;
    setState(() {
      busy = true;
      notice = null;
    });
    try {
      final raw = await channel.invokeMethod<String>('cx', {'mode': mode});
      if (!active || id != revision) return;
      if (raw == null) {
        clear();
        notice = '已取消，本次列表已清除。';
        return;
      }
      if (raw.length > 96000) throw const FormatException();
      final d = jsonDecode(raw) as Map;
      final key = d['scope'];
      final names = d['courses'] as List;
      final rows = d['tasks'] as List;
      if (d['kind'] != 'catalog' ||
          key is! String ||
          !RegExp(r'^[a-f0-9-]{36}$').hasMatch(key) ||
          names.length > 120 ||
          rows.length > 120 ||
          d['partial'] is! bool ||
          names.isEmpty && rows.isEmpty && d['partial'] != true) {
        throw const FormatException();
      }
      final next = names.map((n) => label(n)).toSet();
      final work = <_Work>{
        for (final r in rows)
          (
            title: label(r['title']),
            course: label(r['course'], optional: true),
            due: date(r['due']),
          ),
      };
      final changed = scope != null && scope != key;
      if (changed || replace) clear();
      if (next.isEmpty && work.isEmpty) {
        notice = '本页未识别到可靠的待办，请在原网页核对。';
        partial = true;
        return;
      }
      if (pages >= 20 ||
          tasks.length + work.length > 500 ||
          courses.length + next.length > 500) {
        notice = '本次收录已达上限，请刷新后重试。';
        return;
      }
      scope = key;
      pages++;
      courses.addAll(next);
      tasks.addAll(work);
      partial = partial || d['partial'] == true;
      listCourses = mode == 'courses' && courses.isNotEmpty || tasks.isEmpty;
      if (changed) notice = '登录状态已变化，仅保留新页面。';
      if (pages == 1 && filter.text.isEmpty) {
        final hits = courses.where((s) => widget.query.contains(s)).toList();
        if (hits.length == 1) filter.text = hits.single;
      }
    } catch (_) {
      if (!mounted || id != revision) return;
      clear();
      notice = '未能核对网页。请登录后打开课程或作业列表，再点「收录本页」。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> detail(String title) async {
    if (!active || busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('读取普通作业'),
        content: Text(
          '${title.isEmpty ? "" : "$title\n\n"}在学习通打开要核对的作业，点「读取题目」。图片在本机尝试识别。进入网页后会清除当前列表，避免混用账号。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('打开学习通'),
          ),
        ],
      ),
    );
    if (ok != true || !active) return;
    setState(clear);
    if (mounted) await widget.openSheet(context, title);
  }

  @override
  Widget build(BuildContext context) {
    final c = context;
    final now = DateTime.now().toUtc().add(const Duration(hours: 8));
    final today = DateTime.utc(now.year, now.month, now.day);
    final monday = today.subtract(Duration(days: today.weekday - 1));
    bool matches(_Work t) {
      if (!'${t.course} ${t.title}'.toLowerCase().contains(
        filter.text.trim().toLowerCase(),
      )) {
        return false;
      }
      if (when == '全部') return true;
      final d = t.due?.add(const Duration(hours: 8));
      if (d == null) return false;
      final first = when == '本周'
          ? monday
          : today.add(Duration(days: when == '明天' ? 1 : 0));
      return !d.isBefore(first) &&
          d.isBefore(first.add(Duration(days: when == '本周' ? 7 : 1)));
    }

    final rows = tasks.where(matches).toList()
      ..sort((a, b) {
        final t = (a.due?.millisecondsSinceEpoch ?? 1 << 60).compareTo(
          b.due?.millisecondsSinceEpoch ?? 1 << 60,
        );
        return t != 0
            ? t
            : '${a.course}${a.title}'.compareTo('${b.course}${b.title}');
      });
    final names =
        courses
            .where(
              (s) => s.toLowerCase().contains(filter.text.trim().toLowerCase()),
            )
            .toList()
          ..sort();
    final mode = listCourses ? 'courses' : 'tasks';
    return Scaffold(
      appBar: AppBar(
        title: const Text('学习通助手'),
        actions: [
          IconButton(
            tooltip: '刷新并替换列表',
            onPressed: busy ? null : () => read(mode, replace: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
          if (pages > 0)
            IconButton(
              tooltip: '清除列表',
              onPressed: busy ? null : () => setState(clear),
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(pageInset),
          children: [
            if (pages == 0) ...[
              Text('从学习通收录', style: Theme.of(c).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text(
                '打开课程或作业列表，点网页上方的「收录本页」。可逐页追加不同课程的待办，离开助手后清除。',
                style: TextStyle(height: 1.55, color: muted(c)),
              ),
            ] else ...[
              Text(
                '$pages 页 · ${courses.length} 门课程 · ${tasks.length} 项待办',
                style: rowTitle,
              ),
              Text(
                '${partial ? "部分内容未识别。" : ""}仅本次收录，同名同课同截止时间合并显示。',
                style: TextStyle(color: muted(c)),
              ),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: busy ? null : () => read('tasks'),
                  icon: const Icon(Icons.playlist_add),
                  label: const Text('读取待办'),
                ),
                OutlinedButton(
                  onPressed: busy ? null : () => read('courses'),
                  child: const Text('读取课程'),
                ),
                OutlinedButton(
                  onPressed: busy ? null : () => detail(''),
                  child: const Text('读取题目'),
                ),
              ],
            ),
            if (busy) const LinearProgressIndicator(),
            if (notice != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(notice!),
              ),
            const SizedBox(height: 20),
            if (pages > 0) ...[
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('待办')),
                  ButtonSegment(value: true, label: Text('课程')),
                ],
                selected: {listCourses},
                onSelectionChanged: (v) =>
                    setState(() => listCourses = v.single),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: filter,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: '搜索课程或作业',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: IconButton(
                    onPressed: () => setState(filter.clear),
                    icon: const Icon(Icons.close),
                    tooltip: '清除搜索',
                  ),
                ),
              ),
              if (!listCourses) ...[
                Wrap(
                  spacing: 6,
                  children: [
                    for (final s in ['全部', '今天', '明天', '本周'])
                      ChoiceChip(
                        label: Text(s),
                        selected: when == s,
                        onSelected: (_) => setState(() => when = s),
                      ),
                  ],
                ),
                Text(
                  '按截止时间排序 · 北京时间 · ${tasks.where((t) => t.due == null).length} 项时间未知',
                  style: TextStyle(color: muted(c)),
                ),
                for (final t in rows)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(t.title),
                    subtitle: Text(
                      [
                        if (t.course.isNotEmpty) t.course,
                        if (t.due case final d?)
                          d
                              .add(const Duration(hours: 8))
                              .toString()
                              .substring(0, 16)
                        else
                          '截止时间未知',
                      ].join(' · '),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: busy ? null : () => detail(t.title),
                  ),
              ] else
                for (final name in names)
                  ListTile(
                    title: Text(name),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => setState(() {
                      filter.text = name;
                      listCourses = false;
                      when = '全部';
                    }),
                  ),
              if (listCourses ? names.isEmpty : rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text('当前范围暂无匹配内容，请在原网页核对。'),
                ),
            ],
            const Divider(height: 32),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.phonelink_ring_outlined),
              title: const Text('手机导航'),
              subtitle: const Text('网页无法识别时，授权后在学习通 App 中查找'),
              onTap: busy
                  ? null
                  : () {
                      setState(clear);
                      widget.navigate(c);
                    },
            ),
          ],
        ),
      ),
    );
  }
}
