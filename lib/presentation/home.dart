import 'package:flutter/material.dart';

import '../contracts/campus.dart' show StudyTask;
import '../services/workspace.dart';
import 'design.dart';
import 'model_chat.dart';
import 'work_list.dart';
import 'pages.dart';

class CampusApp extends StatefulWidget {
  const CampusApp({required this.workspace, this.mode, super.key});
  final ValueNotifier<ThemeMode>? mode;
  final Workspace workspace;
  @override
  State<CampusApp> createState() => _CampusAppState();
}

class _CampusAppState extends State<CampusApp> {
  late final mode = widget.mode ?? ValueNotifier(ThemeMode.system);
  ThemeData theme(Brightness brightness) {
    final night = brightness == Brightness.dark;
    final background = night ? Colors.black : const Color(0xfffaf9f7);
    final scheme =
        ColorScheme.fromSeed(
          seedColor: const Color(0xff6251dd),
          brightness: brightness,
        ).copyWith(
          primary: night ? const Color(0xffbfb0ff) : const Color(0xff5846d6),
          surface: background,
        );
    return ThemeData(
      colorScheme: scheme,
      cardTheme: CardThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(panelRadius),
        ),
      ),
      listTileTheme: ListTileThemeData(
        titleTextStyle: rowTitle.copyWith(color: scheme.onSurface),
        contentPadding: const EdgeInsets.symmetric(horizontal: pageInset),
      ),
      scaffoldBackgroundColor: background,
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        centerTitle: true,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontWeight: FontWeight.w600,
          fontSize: 18,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(minimumSize: const Size(48, 50)),
      ),
    );
  }

  @override
  void dispose() {
    mode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => ValueListenableBuilder(
    valueListenable: mode,
    builder: (c, value, child) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'CampusOS',
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      themeMode: value,
      home: Home(widget.workspace, mode),
    ),
  );
}

class Home extends StatefulWidget {
  const Home(this.data, this.mode, {super.key});
  final Workspace data;
  final ValueNotifier<ThemeMode> mode;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  Workspace get data => widget.data;
  final input = TextEditingController();
  final scroll = ScrollController();
  final focus = FocusNode();
  bool expanded = true;
  @override
  void dispose() {
    input.dispose();
    scroll.dispose();
    focus.dispose();
    super.dispose();
  }

  void bottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) {
        scroll.animateTo(
          scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void changeChat(VoidCallback action) {
    setState(() {
      action();
      input.text = data.current.draft;
      expanded = true;
    });
    bottom();
  }

  Future<void> send() async {
    if (!data.preview || data.current.busy || input.text.trim().isEmpty) return;
    final response = data.send(input.text);
    setState(input.clear);
    await response;
    if (mounted) {
      setState(() {});
      bottom();
    }
  }

  Future<void> attach(StudyTask t) async {
    if (data.current.attachment != null && data.current.attachment != t) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('替换当前作业？'),
          content: Text(t.title),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('替换'),
            ),
          ],
        ),
      );
      if (!mounted || confirm != true) return;
    }
    setState(() => data.current.attachment = t);
    focus.requestFocus();
  }

  Future<void> page(Widget target) async {
    focus.unfocus();
    final result = await Navigator.push<StudyTask>(
      context,
      MaterialPageRoute(builder: (_) => target),
    );
    if (!mounted) return;
    setState(() {});
    if (result != null) await attach(result);
  }

  Widget side(BuildContext c) {
    Widget item(IconData icon, String title, VoidCallback action) => ListTile(
      leading: Icon(icon, color: ink(c)),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: () {
        Navigator.pop(context);
        action();
      },
    );
    return Drawer(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: Glass(
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: pageInset),
            child: Column(
              children: [
                const SizedBox(height: 18),
                const ListTile(
                  leading: Mark(34),
                  title: Text(
                    'CampusOS',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 12),
                item(
                  Icons.add_comment_outlined,
                  '新对话',
                  () => changeChat(data.newChat),
                ),
                item(
                  Icons.assignment_outlined,
                  '作业中心',
                  () => page(TasksPage(data)),
                ),
                item(
                  Icons.calendar_month_outlined,
                  '课程表',
                  () => page(WeekPage(data)),
                ),
                item(Icons.hub_outlined, '平台管理', () => page(Platforms(data))),
                Divider(color: line(c)),
                Expanded(
                  child: ListView(
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          '历史对话',
                          style: TextStyle(color: muted(c), fontSize: 13),
                        ),
                      ),
                      for (final thread in data.history)
                        item(
                          Icons.chat_bubble_outline,
                          thread.title,
                          () => changeChat(() => data.current = thread),
                        ),
                    ],
                  ),
                ),
                item(
                  Icons.settings_outlined,
                  '设置',
                  () => page(Preferences(widget.mode)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget welcome(BuildContext c) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 390),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (WorkScope.of(c)?.source != null)
              WorkList(onAll: () => page(TasksPage(data)))
            else ...[
              Container(
                width: 112,
                height: 112,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      accent(c).withValues(alpha: .16),
                      accent(c).withValues(alpha: 0),
                    ],
                  ),
                ),
                child: const Mark(72),
              ),
              const SizedBox(height: 12),
              Text(
                '欢迎来到 CampusOS',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 23,
                  color: ink(c),
                  letterSpacing: -.6,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                WorkScope.of(c) == null
                    ? '用演示作业，试试整理待办和提问。\n目前仅能打开平台登录页，暂不支持同步。'
                    : '连接平台后，可在作业中心读取当前页待办。\n也可以先体验演示作业。',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted(c), fontSize: 14, height: 1.75),
              ),
            ],
            const SizedBox(height: 30),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(224, 52)),
              onPressed: () async {
                await data.startDemo();
                if (mounted) {
                  setState(() {
                    input.text = data.current.draft;
                  });
                }
              },
              child: const Text('先看看', style: rowTitle),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              children: [
                TextButton.icon(
                  onPressed: () => page(Platforms(data)),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('连接平台'),
                ),
                if (ModelScope.of(c) case final session?)
                  TextButton.icon(
                    onPressed: () => modelChat(c, session),
                    icon: const Icon(Icons.chat_bubble_outline, size: 18),
                    label: const Text('模型对话'),
                  ),
              ],
            ),
            if (data.hints.isNotEmpty)
              Text(
                '登录状态请在平台管理中查看',
                style: TextStyle(color: muted(c), fontSize: 12),
              ),
          ],
        ),
      ),
    ),
  );

  Widget feed(BuildContext c) => ListView(
    controller: scroll,
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
    children: [
      Row(
        children: [
          Text(
            '演示数据',
            style: TextStyle(
              color: accent(c),
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
          const Spacer(),
          TextButton(
            onPressed: () => changeChat(data.leaveDemo),
            child: const Text('退出演示'),
          ),
        ],
      ),
      Material(
        color: paper(c),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(panelRadius),
          side: BorderSide(color: line(c)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            ListTile(
              title: const Text(
                '今天先做什么',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 19),
              ),
              trailing: Icon(expanded ? Icons.expand_less : Icons.expand_more),
              onTap: () => setState(() => expanded = !expanded),
            ),
            if (expanded) ...[
              for (final task in data.tasks.take(3))
                TaskRow(task, () => attach(task)),
              Divider(height: 1, color: line(c)),
              TextButton(
                onPressed: () => page(TasksPage(data)),
                child: const Text('查看全部'),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 24),
      for (final message in data.current.messages)
        Align(
          alignment: message.user
              ? Alignment.centerRight
              : Alignment.centerLeft,
          child: Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(c).width * .8,
            ),
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(panelRadius),
              color: message.user ? accent(c).withValues(alpha: .14) : paper(c),
            ),
            child: SelectableText(
              message.body,
              style: const TextStyle(fontSize: 16, height: 1.6),
            ),
          ),
        ),
    ],
  );

  Widget composer(BuildContext c) => Padding(
    padding: const EdgeInsets.fromLTRB(pageInset, 6, pageInset, pageInset),
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(panelRadius),
        boxShadow: [
          BoxShadow(
            blurRadius: 26,
            offset: const Offset(0, 5),
            color: Colors.black.withValues(alpha: .06),
          ),
        ],
      ),
      child: Glass(
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 7, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (data.current.attachment case final t?)
                InputChip(
                  label: Text(t.title),
                  onDeleted: () =>
                      setState(() => data.current.attachment = null),
                ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      focusNode: focus,
                      controller: input,
                      enabled: data.preview,
                      maxLines: 4,
                      minLines: 1,
                      onChanged: (value) => data.current.draft = value,
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        hintStyle: TextStyle(fontSize: 16, color: muted(c)),
                        hintText: !data.preview
                            ? '进入演示后可以体验对话'
                            : '输入问题，或点选上方作业',
                      ),
                    ),
                  ),
                  ValueListenableBuilder(
                    valueListenable: input,
                    builder: (context, value, child) => IconButton.filled(
                      tooltip: '发送',
                      onPressed:
                          data.preview &&
                              value.text.trim().isNotEmpty &&
                              !data.current.busy
                          ? send
                          : null,
                      icon: const Icon(Icons.arrow_upward_rounded),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        radius: panelRadius,
      ),
    ),
  );

  @override
  Widget build(BuildContext c) => Scaffold(
    drawer: side(c),
    body: DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(-.6, -.8),
          radius: 1.35,
          colors: [
            accent(c).withValues(alpha: dark(c) ? 0.08 : .105),
            Colors.transparent,
          ],
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Glass(
              SizedBox(
                height: 56,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Builder(
                        builder: (ctx) => IconButton(
                          tooltip: '打开侧栏',
                          onPressed: () => Scaffold.of(ctx).openDrawer(),
                          icon: const Icon(Icons.menu_rounded),
                        ),
                      ),
                    ),
                    const Text(
                      'CampusOS',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.5,
                      ),
                    ),
                    if (data.preview)
                      Align(
                        alignment: Alignment.centerRight,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 18),
                          child: Text('演示', style: TextStyle(color: accent(c))),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: data.preview
                  ? feed(c)
                  : LayoutBuilder(
                      builder: (c, box) => SingleChildScrollView(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minHeight: box.maxHeight),
                          child: welcome(c),
                        ),
                      ),
                    ),
            ),
            composer(c),
          ],
        ),
      ),
    ),
  );
}
