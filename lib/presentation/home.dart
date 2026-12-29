import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../contracts/campus.dart' show StudyTask;
import '../services/workspace.dart';
import 'about.dart';
import 'campus_skyline.dart';
import 'design.dart';
import 'glyph.dart';
import 'model_chat.dart';
import 'work_list.dart';
import 'pages.dart';

class CampusApp extends StatefulWidget {
  const CampusApp({required this.workspace, this.mode, this.style, super.key});
  final ValueNotifier<ThemeMode>? mode;
  final ValueNotifier<CampusStyle>? style;
  final Workspace workspace;
  @override
  State<CampusApp> createState() => _CampusAppState();
}

class _CampusAppState extends State<CampusApp> {
  late final mode = widget.mode ?? ValueNotifier(ThemeMode.system);
  late final style = widget.style ?? ValueNotifier(CampusStyle.simple);

  ThemeData theme(Brightness brightness, bool tinted) {
    final seed = tinted ? const Color(0xff6447cf) : const Color(0xff215bd7);
    final night = brightness == Brightness.dark;
    final primary = night
        ? (tinted ? const Color(0xffc5b7ff) : const Color(0xff93bbff))
        : seed;
    final background = night
        ? (tinted ? const Color(0xff11101c) : const Color(0xff0e1219))
        : (tinted ? const Color(0xfff5f3fc) : const Color(0xfff5f7fb));
    final surface = night ? const Color(0xff1a202b) : Colors.white;
    final foreground = night
        ? const Color(0xfff1f4fa)
        : const Color(0xff182235);
    final border = foreground.withValues(alpha: night ? .16 : .11);
    final subtle = Color.alphaBlend(
      primary.withValues(alpha: night ? .18 : .10),
      surface,
    );
    final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: brightness)
        .copyWith(
          primary: primary,
          onPrimary: night ? const Color(0xff101629) : Colors.white,
          secondaryContainer: subtle,
          onSecondaryContainer: primary,
          surface: surface,
          onSurface: foreground,
          outlineVariant: border,
          surfaceContainer: Color.alphaBlend(
            foreground.withValues(alpha: .05),
            surface,
          ),
        );
    final control = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(13),
    );
    final panel = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(panelRadius),
    );
    final type = ThemeData(colorScheme: scheme).textTheme;
    final button = FilledButton.styleFrom(
      minimumSize: const Size(48, 48),
      shape: control,
      textStyle: type.labelLarge?.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
    );
    return ThemeData(
      colorScheme: scheme,
      dividerTheme: DividerThemeData(color: border, thickness: 1),
      cardTheme: CardThemeData(
        shape: panel.copyWith(side: BorderSide(color: border)),
        color: surface,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
      ),
      dialogTheme: DialogThemeData(shape: panel, backgroundColor: surface),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        dragHandleColor: foreground.withValues(alpha: .22),
        dragHandleSize: const Size(36, 4),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        shape: control,
        color: surface,
        elevation: 4,
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(shape: WidgetStatePropertyAll(control)),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        border: OutlineInputBorder(
          borderRadius: control.borderRadius.resolve(TextDirection.ltr),
        ),
        hintStyle: TextStyle(color: scheme.onSurfaceVariant, fontSize: 15),
        floatingLabelStyle: TextStyle(
          color: primary,
          fontWeight: FontWeight.w600,
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        side: BorderSide(color: border),
        selectedColor: subtle,
        labelStyle: type.labelLarge,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          shape: control,
          side: BorderSide(color: border),
          backgroundColor: surface,
          selectedBackgroundColor: subtle,
          foregroundColor: foreground,
          selectedForegroundColor: primary,
          minimumSize: const Size(0, 48),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: foreground,
        titleTextStyle: type.titleMedium?.merge(rowTitle),
        subtitleTextStyle: type.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
          fontSize: 13,
          height: 1.5,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: pageInset),
      ),
      scaffoldBackgroundColor: background,
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        centerTitle: true,
        scrolledUnderElevation: 0,
        titleTextStyle: type.titleMedium?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w600,
          fontSize: 18,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(style: button),
      outlinedButtonTheme: OutlinedButtonThemeData(style: button),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: control,
          textStyle: type.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  WorkInbox? _inbox;
  Object _scope = Object();

  // Only track touches that started outside the active text field. Let
  // buttons, text selection and scrollables handle the same gesture.
  EditableTextTapOutsideIntent? _outside;

  Object? _beginTouch(EditableTextTapOutsideIntent intent) {
    final node = intent.focusNode;
    if (intent.pointerDownEvent.kind != PointerDeviceKind.touch) {
      node.unfocus();
    } else {
      final editor = node.context
          ?.findAncestorWidgetOfExactType<EditableText>();
      if (editor?.readOnly == false) _outside = intent;
    }
    return null;
  }

  void _finishTouch(PointerEvent event) {
    final intent = _outside;
    if (intent == null || event.pointer != intent.pointerDownEvent.pointer) {
      return;
    }
    if (event is PointerMoveEvent) {
      final slop =
          MediaQuery.gestureSettingsOf(context).touchSlop ?? kTouchSlop;
      final delta = event.position - intent.pointerDownEvent.position;
      if (delta.distance <= slop) return;
    }
    _outside = null;
    if (event is! PointerCancelEvent && intent.focusNode.hasPrimaryFocus) {
      intent.focusNode.unfocus();
    }
  }

  Widget _keyboardArea(BuildContext c, Widget? child) => Listener(
    onPointerMove: _finishTouch,
    onPointerUp: _finishTouch,
    onPointerCancel: _finishTouch,
    child: Actions(
      actions: {
        EditableTextTapOutsideIntent:
            CallbackAction<EditableTextTapOutsideIntent>(onInvoke: _beginTouch),
      },
      child: UpdateHost(child: child!),
    ),
  );

  @override
  void didUpdateWidget(CampusApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.workspace, widget.workspace)) {
      _inbox?.dispose();
      _inbox = null;
      _scope = Object();
    }
  }

  @override
  void dispose() {
    _inbox?.dispose();
    if (widget.mode == null) mode.dispose();
    if (widget.style == null) style.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final app = StyleScope(
      notifier: style,
      child: ValueListenableBuilder(
        valueListenable: mode,
        builder: (c, value, child) => MaterialApp(
          key: ObjectKey(_scope),
          debugShowCheckedModeBanner: false,
          title: 'CampusOS',
          theme: theme(Brightness.light, glass(c)),
          darkTheme: theme(Brightness.dark, glass(c)),
          themeMode: value,
          builder: _keyboardArea,
          home: Home(widget.workspace, mode),
        ),
      ),
    );
    // Never inherit a reader from a previous workspace, even when a parent
    // keeps the same injected inbox. The parent owns its lifetime.
    final workspace = widget.workspace;
    if (!workspace.supportsWork) return WorkScope(notifier: null, child: app);
    final supplied = WorkScope.of(c);
    if (supplied != null && supplied.bindOnce(_scope)) return app;
    _inbox ??= WorkInbox(
      workspace.readWork,
      workspace.visitWork,
      onCancel: workspace.cancelWork,
    );
    return WorkScope(notifier: _inbox, child: app);
  }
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
  final homeDraft = TextEditingController();
  TextEditingController get composerInput => data.preview ? input : homeDraft;
  final scroll = ScrollController();
  final focus = FocusNode();
  bool expanded = true;
  @override
  void dispose() {
    input.dispose();
    homeDraft.dispose();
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
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      tileColor: icon == Icons.add_comment_outlined
          ? Theme.of(c).colorScheme.secondaryContainer
          : null,
      leading: Glyph(
        icon,
        color: icon == Icons.add_comment_outlined ? accent(c) : ink(c),
        size: 21,
      ),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: () {
        Navigator.pop(context);
        action();
      },
    );
    return Drawer(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: SurfacePanel(
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: pageInset),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    children: [
                      const SizedBox(height: 18),
                      const ListTile(
                        leading: Mark(34),
                        title: Text(
                          'CampusOS',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                          ),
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
                      item(
                        Icons.hub_outlined,
                        '平台管理',
                        () => page(Platforms(data)),
                      ),
                      Divider(color: line(c)),
                      if (data.history.isNotEmpty)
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
                Divider(color: line(c)),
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

  Widget welcome(BuildContext c) {
    final inbox = WorkScope.of(c);
    final session = ModelScope.of(c);
    final hasTasks = inbox?.source != null;
    Widget action(
      IconData icon,
      String title,
      String subtitle,
      VoidCallback open,
    ) => ListTile(
      leading: Glyph(icon, size: 23, color: accent(c)),
      title: Text(title),
      subtitle: Text(subtitle),
      minTileHeight: 74,
      trailing: Glyph(Icons.chevron_right_rounded, size: 18, color: muted(c)),
      onTap: open,
    );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasTasks)
                WorkList(onAll: () => page(TasksPage(data)))
              else ...[
                if (MediaQuery.viewInsetsOf(c).bottom == 0)
                  CustomPaint(
                    size: const Size(238, 97),
                    painter: CampusSkyline(accent(c), paper(c)),
                  ),
                const SizedBox(height: 20),
                Text(
                  '今天想学点什么？',
                  textAlign: TextAlign.center,
                  style: Theme.of(c).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.6,
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    if (session != null) ...[
                      action(
                        Icons.chat_bubble_outline,
                        '模型对话',
                        '提问、整理思路或复习知识点',
                        () => modelChat(c, session),
                      ),
                      const Divider(height: 1, indent: 56),
                    ],
                    if (inbox != null && !hasTasks) ...[
                      action(
                        Icons.assignment_outlined,
                        '作业中心',
                        '读取平台当前页的待办',
                        () => page(TasksPage(data)),
                      ),
                      const Divider(height: 1, indent: 56),
                    ],
                    action(
                      Icons.link,
                      '连接平台',
                      inbox == null
                          ? '仅打开登录页，暂不支持同步'
                          : data.hints.isEmpty
                          ? '学习通、U 校园、MOOC'
                          : '查看各平台的登录状态',
                      () => page(Platforms(data)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '体验演示作业',
                    style: TextStyle(color: muted(c), fontSize: 14),
                  ),
                  TextButton.icon(
                    iconAlignment: IconAlignment.end,
                    icon: const Glyph(Icons.arrow_forward, size: 16),
                    label: const Text('先看看'),
                    onPressed: () async {
                      focus.unfocus();
                      inbox?.clear();
                      await data.startDemo();
                      if (!mounted) return;
                      setState(() => input.text = data.current.draft);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  EdgeInsets gutters(BuildContext c, double top, double bottom) {
    final inset = ((MediaQuery.sizeOf(c).width - 720) / 2).clamp(
      pageInset,
      double.infinity,
    );
    return EdgeInsets.fromLTRB(inset, top, inset, bottom);
  }

  Widget feed(BuildContext c) => ListView(
    controller: scroll,
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    padding: gutters(c, 12, 18),
    children: [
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
              title: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('今天先做什么', style: rowTitle),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                  ),
                ],
              ),
              trailing: TextButton(
                onPressed: () => page(TasksPage(data)),
                child: const Text('查看全部'),
              ),
              onTap: () => setState(() => expanded = !expanded),
            ),
            if (expanded) ...[
              for (final task in data.tasks.take(3)) ...[
                Divider(
                  height: 1,
                  indent: pageInset,
                  endIndent: pageInset,
                  color: line(c),
                ),
                TaskRow(task, () => attach(task)),
              ],
            ],
          ],
        ),
      ),
      const SizedBox(height: 20),
      for (final message in data.current.messages)
        bubble(c, message.user, message.body),
    ],
  );

  Widget bubble(BuildContext c, bool user, String body) {
    final tinted = glass(c);
    final (fill, text) = switch ((user, tinted)) {
      (true, true) => (const Color(0xffded4ff), Colors.black),
      (true, false) => (const Color(0xff0965cf), Colors.white),
      (false, true) => (Colors.transparent, ink(c)),
      (false, false) => (ink(c).withValues(alpha: .065), ink(c)),
    };
    final reply = !user && tinted;
    return Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(c).width * (reply ? .92 : .8),
        ),
        margin: const EdgeInsets.only(bottom: 14),
        padding: reply
            ? EdgeInsets.zero
            : const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(panelRadius),
          color: fill,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (reply) ...[const Mark(22), const SizedBox(width: 10)],
            Flexible(
              child: SelectableText(
                body,
                style: TextStyle(fontSize: 16, height: 1.55, color: text),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget composer(BuildContext c) {
    final task = data.current.attachment;
    final chip = task == null
        ? null
        : InputChip(
            shape: const StadiumBorder(),
            side: BorderSide.none,
            backgroundColor: accent(c).withValues(alpha: .10),
            label: Text(task.title, overflow: TextOverflow.ellipsis),
            onDeleted: () => setState(() => data.current.attachment = null),
          );
    final radius = task != null ? panelRadius : 22.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!glass(c) && chip != null)
          Padding(
            padding: const EdgeInsets.only(left: pageInset),
            child: chip,
          ),
        TextFieldTapRegion(
          child: inputBar(c, glass(c) ? chip : null, radius, ModelScope.of(c)),
        ),
      ],
    );
  }

  Widget inputBar(
    BuildContext c,
    Widget? chip,
    double radius,
    ModelSession? session,
  ) => Padding(
    key: const ValueKey('composer'),
    padding: gutters(c, 6, pageInset),
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            blurRadius: 26,
            offset: const Offset(0, 5),
            color: Colors.black.withValues(alpha: .06),
          ),
        ],
      ),
      child: SurfacePanel(
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 7, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (chip != null) ...[chip, Divider(height: 1, color: line(c))],
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: ValueKey(data.preview),
                      focusNode: focus,
                      controller: composerInput,
                      autocorrect: false,
                      enableIMEPersonalizedLearning: false,
                      maxLines: 4,
                      minLines: 1,
                      onChanged: data.preview
                          ? (value) => data.current.draft = value
                          : null,
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        isDense: true,
                        hintStyle: TextStyle(fontSize: 16, color: muted(c)),
                        hintText: data.preview
                            ? '输入问题，或点选上方作业'
                            : session == null
                            ? '模型不可用，可先体验演示'
                            : '输入问题，带到模型对话',
                      ),
                    ),
                  ),
                  ValueListenableBuilder(
                    valueListenable: composerInput,
                    builder: (context, value, child) {
                      VoidCallback? action;
                      if (value.text.trim().isNotEmpty) {
                        if (data.preview) {
                          if (!data.current.busy) action = send;
                        } else if (session != null) {
                          action = () {
                            focus.unfocus();
                            modelChat(c, session, homeDraft: homeDraft);
                          };
                        }
                      }
                      return IconButton.filled(
                        tooltip: data.preview ? '发送' : '带到模型对话',
                        onPressed: action,
                        icon: const Icon(Icons.arrow_upward_rounded),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        radius: radius,
      ),
    ),
  );

  @override
  Widget build(BuildContext c) => Scaffold(
    drawer: side(c),
    body: CustomPaint(
      painter: glass(c) ? const GlassBackdrop() : null,
      child: SafeArea(
        child: Column(
          children: [
            SurfacePanel(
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
                          icon: const Glyph(Icons.menu_rounded),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!data.preview) ...[
                          const Mark(24),
                          const SizedBox(width: 7),
                        ],
                        const Text(
                          'CampusOS',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.5,
                          ),
                        ),
                      ],
                    ),
                    if (data.preview)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () => changeChat(data.leaveDemo),
                          child: const Text('退出演示'),
                        ),
                      ),
                  ],
                ),
              ),
              header: true,
              radius: 18,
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
