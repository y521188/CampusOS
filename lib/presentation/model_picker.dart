import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design.dart';
import 'glyph.dart';

/// Android's ModelDirectory (bound in MainActivity) answers load with
/// an empty map on first use. Missing hosts keep the manual-only form.
/// Only a provider ID crosses the channel for a lookup, never an API key.
const modelDirectory = MethodChannel('org.campusos/model-directory');

class ModelPicker extends StatefulWidget {
  const ModelPicker(this.provider, this.label, this.current, {super.key});

  // Empty is never a valid model ID. Back returns null and keeps focus unchanged.
  static const manual = '';
  static const supported = {'deepseek', 'openai', 'openRouter'};
  final String provider, label, current;

  @override
  State<ModelPicker> createState() => _ModelPickerState();
}

class _ModelPickerState extends State<ModelPicker> {
  final search = TextEditingController();
  var rows = <({String id, String name})>[];
  bool loading = false;
  String? issue;

  @override
  void initState() {
    super.initState();
    fetch();
  }

  @override
  void dispose() {
    if (loading) _cancel();
    search.dispose();
    super.dispose();
  }

  Future<void> _cancel() async {
    try {
      await modelDirectory.invokeMethod<void>('cancel');
    } catch (_) {
      // Native pause and engine disposal also retire pending requests.
    }
  }

  Future<void> fetch() async {
    if (loading) return;
    setState(() {
      loading = true;
      issue = null;
      rows.clear();
    });
    try {
      final data = await modelDirectory.invokeListMethod<Map>(
        'list',
        widget.provider,
      );
      if (!mounted) return;
      if (data == null) {
        issue = '已取消获取';
      } else {
        rows = [
          for (final row in data)
            (id: row['id'] as String, name: row['name'] as String),
        ];
        if (rows.isEmpty) issue = '服务商未返回可选模型，可返回手填';
      }
    } catch (e) {
      issue = e is PlatformException && {'denied', 'invalid'}.contains(e.code)
          ? '请检查密钥和模型列表访问权限'
          : '暂时无法获取模型，请重试或返回手填';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = search.text.trim().toLowerCase();
    final matches = rows
        .where(
          (row) =>
              row.id.toLowerCase().contains(query) ||
              row.name.toLowerCase().contains(query),
        )
        .toList();
    final current = matches.indexWhere((row) => row.id == widget.current);
    if (current > 0) matches.insert(0, matches.removeAt(current));
    final compact =
        MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom <
        300;
    void manual() => Navigator.pop(context, ModelPicker.manual);
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.label} 模型'),
        actions: [
          if (!loading && compact)
            IconButton(
              tooltip: '手动填写模型 ID',
              icon: const Icon(Icons.edit_outlined),
              onPressed: manual,
            ),
          IconButton(
            tooltip: '刷新模型',
            onPressed: loading ? null : fetch,
            icon: const Glyph(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (loading) const LinearProgressIndicator(),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: pageInset,
                vertical: compact ? 0 : 8,
              ),
              child: TextField(
                controller: search,
                enabled: rows.isNotEmpty,
                autocorrect: false,
                enableIMEPersonalizedLearning: false,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: '搜索模型名称或 ID',
                  filled: true,
                  fillColor: paper(context),
                  border: OutlineInputBorder(
                    borderSide: BorderSide.none,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  suffixIcon: search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空搜索',
                          onPressed: () => setState(search.clear),
                          icon: const Icon(Icons.clear),
                        ),
                ),
              ),
            ),
            Expanded(
              child: loading || issue != null || matches.isEmpty
                  ? ListView(
                      padding: const EdgeInsets.all(pageInset),
                      children: [
                        Text(
                          loading ? '正在获取模型…' : issue ?? '没有匹配的模型',
                          textAlign: TextAlign.center,
                        ),
                        if (issue != null)
                          TextButton(
                            onPressed: fetch,
                            child: const Text('重新获取'),
                          ),
                      ],
                    )
                  : ListView.separated(
                      key: ValueKey(query),
                      separatorBuilder: (c, i) => i == 0
                          ? const SizedBox.shrink()
                          : Divider(
                              height: 1,
                              indent: pageInset,
                              color: line(c),
                            ),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: matches.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          final kind = widget.provider == 'openRouter'
                              ? '公开目录'
                              : '服务商目录';
                          return Padding(
                            padding: const EdgeInsets.all(pageInset),
                            child: Text(
                              '$kind · ${matches.length} 项，部分模型可能不支持对话',
                              style: TextStyle(color: muted(context)),
                            ),
                          );
                        }
                        final row = matches[index - 1];
                        final selected = row.id == widget.current;
                        return ListTile(
                          tileColor: paper(context),
                          selectedTileColor: Theme.of(context)
                              .colorScheme
                              .secondaryContainer,
                          title: Text(row.name),
                          subtitle: row.name == row.id ? null : Text(row.id),
                          selected: selected,
                          trailing: selected ? const Icon(Icons.check) : null,
                          onTap: () => Navigator.pop(context, row.id),
                        );
                      },
                    ),
            ),
            if (!loading && !compact)
              Material(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Divider(height: 1, color: line(context)),
                    TextButton.icon(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: manual,
                      label: const Text('手动填写模型 ID'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
