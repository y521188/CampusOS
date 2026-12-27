import 'package:flutter/material.dart';

import '../services/prompt_library.dart';
import 'design.dart';

Future<String?> pickPrompt(
  BuildContext context,
  PromptLibrary library,
  bool Function() current,
  int room,
) async {
  try {
    return await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => _Prompts(library, current, room)),
    );
  } finally {
    library.close();
  }
}

class _Prompts extends StatefulWidget {
  const _Prompts(this.library, this.current, this.room);
  final PromptLibrary library;
  final bool Function() current;
  final int room;

  @override
  State<_Prompts> createState() => _PromptsState();
}

enum _Page { list, view, edit, remove }

class _PromptsState extends State<_Prompts> with WidgetsBindingObserver {
  PromptLibrary get library => widget.library;
  final query = TextEditingController();
  final name = TextEditingController();
  final body = TextEditingController();
  var page = _Page.list;
  SavedPrompt? focus;
  bool busy = true, stale = false, failed = false;
  String? error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) load();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      retire();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    library.close();
    query.dispose();
    name.dispose();
    body.dispose();
    super.dispose();
  }

  void reset() {
    error = null;
    page = _Page.list;
    focus = null;
    body.clear();
    name.clear();
  }

  void retire() {
    if (stale || !mounted) return;
    library.close();
    setState(() {
      stale = true;
      busy = false;
      reset();
      query.clear();
    });
  }

  bool valid() {
    if (!mounted || stale) return false;
    if (ModalRoute.isCurrentOf(context) == true && widget.current()) {
      return true;
    }
    retire();
    return false;
  }

  Future<void> apply(Future<String?> Function() action) async {
    if (!valid()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await action();
      if (!mounted || !valid()) return;
      if (result != null) {
        Navigator.pop(context, result);
        return;
      }
      setState(() {
        reset();
        failed = false;
        busy = false;
        query.clear();
      });
    } on FormatException catch (e) {
      if (valid()) {
        setState(() {
          busy = false;
          error = e.message;
        });
      }
    } catch (_) {
      if (valid()) {
        setState(() {
          reset();
          busy = false;
          failed = true;
        });
      }
    }
  }

  void load() => apply(() async {
    await library.load();
    return null;
  });

  void back() {
    if (busy) return;
    if (page == _Page.list) {
      Navigator.pop(context);
    } else if (valid()) {
      setState(() {
        if (page == _Page.view || focus == null) {
          reset();
        } else {
          page = _Page.view;
          error = null;
        }
      });
    }
  }

  void edit() {
    if (!valid()) return;
    setState(() {
      name.text = focus?.name ?? '';
      body.text = focus?.text ?? '';
      page = _Page.edit;
    });
  }

  @override
  Widget build(BuildContext context) => PopScope<String>(
    canPop: !busy && page == _Page.list,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) back();
    },
    child: Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: back),
        title: Text(switch (page) {
          _Page.list => '常用指令',
          _Page.edit => focus == null ? '新建指令' : '编辑指令',
          _Page.remove => '删除指令',
          _Page.view => '预览指令',
        }),
      ),
      body: SafeArea(
        child: busy
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: [
                  if (stale)
                    const Text('指令库已关闭，请从当前对话重新打开。')
                  else if (failed) ...[
                    const Text('本机指令已变更或暂时无法读取，请重新核对。'),
                    TextButton(onPressed: load, child: const Text('重新读取')),
                  ] else
                    ...switch (page) {
                      _Page.list => listing(),
                      _Page.edit => editor(),
                      _ => preview(focus!),
                    },
                ],
              ),
      ),
    ),
  );

  List<Widget> listing() {
    final matches = library.search(query.text);
    final count = library.items.length;
    return [
      Text(
        '只保存在当前账号和模型下。选中后可预览，加入草稿前不会带入对话。',
        style: TextStyle(color: muted(context)),
      ),
      const SizedBox(height: 18),
      TextField(
        controller: query,
        maxLength: 64,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search),
          hintText: '搜索名称、正文或 /指令',
          counterText: '',
        ),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Text(
            '$count / ${PromptLibrary.maxItems}',
            style: TextStyle(color: muted(context)),
          ),
          const Spacer(),
          TextButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('新建指令'),
            onPressed: count < PromptLibrary.maxItems ? edit : null,
          ),
        ],
      ),
      if (matches.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 42),
          child: Text(
            count == 0 ? '把常用的写作、翻译或分析要求保存到这里。' : '没有匹配的指令',
            textAlign: TextAlign.center,
          ),
        ),
      for (final item in matches)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            '/${item.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            item.text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            if (valid()) {
              setState(() {
                focus = item;
                page = _Page.view;
              });
            }
          },
        ),
    ];
  }

  List<Widget> editor() => [
    TextField(
      controller: name,
      maxLength: PromptLibrary.maxName,
      decoration: const InputDecoration(labelText: '名称', hintText: '例如 会议纪要'),
    ),
    TextField(
      controller: body,
      maxLength: PromptLibrary.maxText,
      minLines: 6,
      maxLines: 14,
      decoration: const InputDecoration(
        labelText: '指令正文',
        alignLabelWithHint: true,
      ),
    ),
    const Text('名称以文字或数字开头，可用空格、短横线和下划线。请勿保存链接、联系方式或密钥。'),
    if (error != null)
      Text(
        error!,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    const SizedBox(height: 20),
    FilledButton(
      onPressed: () => apply(() async {
        if (focus == null) {
          await library.create(name.text, body.text);
        } else {
          await library.edit(focus!, name.text, body.text);
        }
        return null;
      }),
      child: const Text('保存到本机'),
    ),
  ];

  List<Widget> preview(SavedPrompt item) {
    final fits = item.text.length <= widget.room;
    return [
      Text('/${item.name}', style: rowTitle),
      const SizedBox(height: 14),
      Text(item.text, style: const TextStyle(fontSize: 17, height: 1.55)),
      const SizedBox(height: 28),
      if (page == _Page.remove) ...[
        const Text('删除这条本机指令？已加入草稿的内容会保留。'),
        const SizedBox(height: 12),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: () => apply(() async {
            await library.remove(item);
            return null;
          }),
          child: const Text('确认删除'),
        ),
        TextButton(onPressed: back, child: const Text('取消')),
      ] else ...[
        Text(
          fits ? '追加到当前草稿，由你核对后发送。' : '加入后超过 8000 字，请先精简草稿或指令。',
          style: TextStyle(color: muted(context)),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: fits
              ? () => apply(() => library.readForDraft(item))
              : null,
          icon: const Icon(Icons.playlist_add),
          label: const Text('加入草稿'),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 18,
          children: [
            TextButton(onPressed: edit, child: const Text('编辑指令')),
            TextButton(
              onPressed: () {
                if (valid()) setState(() => page = _Page.remove);
              },
              child: const Text('删除指令'),
            ),
          ],
        ),
      ],
    ];
  }
}
