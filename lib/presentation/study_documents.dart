import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design.dart';

Future<String?> pickStudyDocument(BuildContext context) async {
  if (ModalRoute.of(context)?.isCurrent != true) return null;
  FocusScope.of(context).unfocus();
  return Navigator.push<String>(
    context,
    MaterialPageRoute(builder: (_) => const _Review()),
  );
}

class _Review extends StatefulWidget {
  const _Review();
  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  static const channel = MethodChannel('org.campusos/documents');
  static int sequence = 0;
  final id = ++sequence;
  final editor = TextEditingController();
  final edits = <int, String>{};
  int index = 0;
  int count = 0;
  int? sliding;
  String kind = '';
  String original = '';
  String? error;
  bool ocr = false;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) read();
    });
  }

  static Future<void> release(int id) async {
    try {
      await channel.invokeMethod<void>('close', {'id': id});
    } on PlatformException {
      // The activity also releases its document on destruction.
    } on MissingPluginException {
      // Already detached.
    }
  }

  @override
  void dispose() {
    release(id);
    editor.dispose();
    super.dispose();
  }

  Future<void> read([int? target]) async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    FocusScope.of(context).unfocus();
    if (count > 0) {
      if (editor.text != original) {
        edits[index] = editor.text;
      } else {
        edits.remove(index);
      }
      if (edits.values.fold(0, (n, s) => n + s.length) > 200000) {
        setState(() => error = '已编辑的内容较长，请先选取需要的段落。');
        return;
      }
    }
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final value = await channel.invokeMapMethod<String, dynamic>(
        target == null ? 'open' : 'page',
        {'id': id, 'index': ?target},
      );
      if (!mounted || ModalRoute.of(context)?.isActive != true) return;
      if (value == null) {
        if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
        return;
      }
      final pages = value['count'] as int;
      final text = value['text'] as String;
      final format = value['kind'] as String;
      if (pages <= (target ?? 0)) throw const FormatException();
      count = pages;
      index = target ?? 0;
      kind = format;
      original = text;
      ocr = value['ocr'] == true;
      editor.text = edits[index] ?? text;
    } catch (e) {
      error = switch (e is PlatformException ? e.code : '') {
        'large' => '文件超过 12 MB 或展开后内容过多，请拆分后重试。',
        'legacy' => '请将旧版文件另存为 DOCX、PPTX 或 PDF。',
        'unavailable' => '暂时无法打开系统文件选择器。',
        'timeout' => '读取超时，请选择本机文件后重试。',
        'busy' => '上一次读取尚未结束，请稍后重试。',
        _ =>
          count == 0
              ? '无法读取。请选择未加密的 PDF、DOCX、PPTX、TXT 或 Markdown。'
              : '这页未能读取，已保留当前内容，请重试或换页。',
      };
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  String excerpt(TextEditingValue value) {
    final range = value.selection;
    if (range.isValid && !range.isCollapsed && range.end <= value.text.length) {
      return range.textInside(value.text).trim();
    }
    return value.text.trim();
  }

  void insert() {
    final text = excerpt(editor.value);
    if (!loading &&
        text.isNotEmpty &&
        text.length <= 6000 &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, text);
    }
  }

  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(title: const Text('文档摘录')),
    body: SafeArea(
      child: loading
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('正在本机读取文档…'),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      error!,
                      style: TextStyle(color: Theme.of(c).colorScheme.error),
                    ),
                  ),
                if (count == 0)
                  FilledButton(onPressed: read, child: const Text('重新选择文档'))
                else ...[
                  Row(
                    children: [
                      IconButton(
                        tooltip: '上一页',
                        onPressed: index == 0 ? null : () => read(index - 1),
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Expanded(
                        child: Text(
                          '$kind  ·  ${(sliding ?? index) + 1} / $count',
                          textAlign: TextAlign.center,
                          style: rowTitle,
                        ),
                      ),
                      IconButton(
                        tooltip: '下一页',
                        onPressed: index + 1 >= count
                            ? null
                            : () => read(index + 1),
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                  if (count > 4)
                    Slider(
                      label: '第 ${(sliding ?? index) + 1} 页',
                      value: (sliding ?? index).toDouble(),
                      max: (count - 1).toDouble(),
                      divisions: count - 1,
                      onChanged: (n) => setState(() => sliding = n.round()),
                      onChangeEnd: (n) {
                        setState(() => sliding = null);
                        if (n.round() != index) read(n.round());
                      },
                    ),
                  const SizedBox(height: 8),
                  Text(
                    '${ocr ? '本页由本机识别，请检查数字和公式。' : ''}'
                    '${kind == 'PDF' && original.length >= 30000 ? '仅预览本页前 30000 字。' : ''}'
                    '可直接修改文字，或长按选取段落。只使用本页摘录，不上传原文件。',
                    style: TextStyle(color: muted(c), height: 1.5),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    key: ValueKey(index),
                    controller: editor,
                    minLines: 6,
                    maxLines: 15,
                    maxLength: 30000,
                    maxLengthEnforcement: MaxLengthEnforcement.enforced,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    decoration: InputDecoration(
                      hintText: '本页没有可用文字，可手动输入或切换页面',
                      filled: true,
                      fillColor: paper(c),
                      counterText: '',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  ValueListenableBuilder(
                    valueListenable: editor,
                    builder: (c, v, _) {
                      final n = excerpt(v).length;
                      return FilledButton(
                        onPressed: n == 0 || n > 6000 ? null : insert,
                        child: Text(
                          n > 6000 ? '请选取 6000 字以内的段落' : '使用摘录 · $n 字',
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
    ),
  );
}
