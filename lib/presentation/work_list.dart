import 'package:flutter/material.dart';

import '../contracts/campus.dart';
import 'design.dart';

typedef PageResult = ({String state, List<StudyTask> tasks});
typedef ReadPage = Future<PageResult> Function(Campus, bool);
typedef VisitSite = Future<bool> Function(Campus, bool);

class WorkScope extends InheritedNotifier<WorkInbox> {
  const WorkScope({required super.notifier, required super.child, super.key});

  static WorkInbox? of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<WorkScope>()?.notifier;
}

class WorkInbox extends ChangeNotifier {
  WorkInbox(this._read, this._visit);
  final ReadPage _read;
  final VisitSite _visit;
  Campus? source;
  bool ai = false;
  bool busy = false;
  List<StudyTask> tasks = const [];
  String? notice;

  void clear() {
    source = null;
    tasks = const [];
    notice = null;
    notifyListeners();
  }

  Future<void> read(Campus campus, bool uai) async {
    if (busy) return;
    busy = true;
    clear();
    source = campus;
    ai = uai;
    try {
      final page = await _read(campus, uai);
      final valid =
          page.tasks.isNotEmpty && page.tasks.every((t) => t.campus == campus);
      if (valid && (page.state == 'page' || page.state == 'partial')) {
        tasks = page.tasks;
        notice = page.state == 'page' ? '仅显示当前页' : '只读到部分作业，请在原平台核对';
      } else {
        notice = switch (page.state) {
          'login' => '请登录后再打开作业列表',
          'unavailable' => '暂时无法读取，请重试',
          _ => '未识别到作业列表，请在原平台核对',
        };
      }
    } catch (_) {
      notice = '暂时无法读取，请重试';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> visit() async {
    final campus = source;
    if (busy || campus == null) return;
    busy = true;
    notifyListeners();
    try {
      if (await _visit(campus, ai)) {
        clear();
      } else {
        notice = '未能打开原平台，请重试';
      }
    } catch (_) {
      notice = '未能打开原平台，请重试';
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}

class ReadButton extends StatelessWidget {
  const ReadButton({super.key});

  @override
  Widget build(BuildContext c) {
    final inbox = WorkScope.of(c);
    if (inbox == null) return const SizedBox.shrink();
    return FilledButton.icon(
      icon: const Icon(Icons.assignment_outlined),
      label: Text(inbox.busy ? '正在打开平台…' : '读取作业'),
      onPressed: inbox.busy
          ? null
          : () async {
              final choice = await showModalBottomSheet<(Campus, bool)>(
                context: c,
                showDragHandle: true,
                useSafeArea: true,
                builder: (context) => SafeArea(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      const ListTile(
                        title: Text('读取作业', style: rowTitle),
                        subtitle: Text('在平台网页中打开作业列表，再点返回。仅读取这一页的待办。'),
                      ),
                      for (final campus in Campus.values)
                        for (final ai
                            in campus == Campus.unipus
                                ? [false, true]
                                : [false])
                          ListTile(
                            leading: CampusIcon(campus),
                            title: Text(
                              campus == Campus.unipus
                                  ? (ai ? 'U 校园 AI 版' : 'U 校园普通版')
                                  : campus.label,
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => Navigator.pop(context, (campus, ai)),
                          ),
                    ],
                  ),
                ),
              );
              if (choice != null && c.mounted) {
                await inbox.read(choice.$1, choice.$2);
              }
            },
    );
  }
}

class WorkList extends StatelessWidget {
  const WorkList({this.onAll, super.key});
  final VoidCallback? onAll;

  @override
  Widget build(BuildContext c) {
    final inbox = WorkScope.of(c)!;
    final source = inbox.source;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onAll == null) const ReadButton(),
        if (source != null) ...[
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            color: paper(c),
            elevation: 0,
            child: Column(
              children: [
                ListTile(
                  title: Text(inbox.ai ? 'U 校园 AI 版' : source.label),
                  subtitle: Text(inbox.notice ?? '正在读取…'),
                  trailing: onAll == null
                      ? null
                      : TextButton(onPressed: onAll, child: const Text('查看全部')),
                ),
                for (final task in inbox.tasks.take(
                  onAll == null ? inbox.tasks.length : 3,
                )) ...[
                  Divider(height: 1, color: line(c)),
                  TaskRow(task, () => details(c, inbox, task)),
                ],
                if (onAll == null && !inbox.busy)
                  TextButton.icon(
                    onPressed: inbox.visit,
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('去原平台'),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Future<void> details(BuildContext c, WorkInbox inbox, StudyTask task) async {
    final open = await showModalBottomSheet<bool>(
      context: c,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(pageInset),
          shrinkWrap: true,
          children: [
            Text(task.title, style: rowTitle),
            if (task.course.isNotEmpty) Text(task.course),
            Text('${task.campus.label} · ${deadline(task)}'),
            const SizedBox(height: 16),
            const Text('请在原平台找到这项作业，核对要求和提交状态。'),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('去原平台'),
            ),
          ],
        ),
      ),
    );
    if (open == true && c.mounted && inbox.tasks.contains(task)) {
      await inbox.visit();
    }
  }
}
