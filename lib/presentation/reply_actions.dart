import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design.dart';
import 'glyph.dart';

/// Local drafts, clipboard writes and explicitly confirmed conversation copies.
/// It never sends a request, rewrites an existing turn or reads the clipboard.
class ReplyActions extends StatelessWidget {
  const ReplyActions({
    super.key,
    required this.question,
    required this.answer,
    required this.draft,
    required this.current,
    required this.append,
    this.branch,
    this.verify,
  });

  final String question, answer;
  final String Function() draft;
  final bool Function() current;
  final ValueChanged<String> append;
  final VoidCallback? branch;
  final VoidCallback? verify;

  Future<void> copy(BuildContext context) async {
    if (!current()) return;
    var result = '已复制回答原文';
    try {
      await Clipboard.setData(ClipboardData(text: answer));
    } on PlatformException {
      result = '复制失败，请长按选择文字';
    } on MissingPluginException {
      result = '无法使用剪贴板';
    }
    if (!context.mounted || !current()) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(result)));
  }

  Future<void> compose(BuildContext context, bool quote) async {
    if (!current()) return;
    FocusScope.of(context).unfocus();
    final before = draft();
    final part = await showDialog<String>(
      context: context,
      builder: (c) => _Excerpt(
        original: quote ? answer : question,
        quote: quote,
        draft: before,
      ),
    );
    if (part == null || !context.mounted || !current() || before != draft()) {
      return;
    }
    append(part);
  }

  @override
  Widget build(BuildContext context) => Wrap(
    children: [
      for (final (icon, label, action) in [
        (Icons.copy_rounded, '复制回答原文', () => copy(context)),
        (Icons.format_quote_rounded, '引用回答', () => compose(context, true)),
        (Icons.edit_outlined, '重新编辑问题', () => compose(context, false)),
        if (branch case final fork?)
          (Icons.call_split_rounded, '从这里新建对话', fork),
        if (verify case final check?)
          (Icons.fact_check_outlined, '核验回答', check),
      ])
        IconButton(
          tooltip: label,
          icon: Glyph(icon),
          onPressed: action,
          color: muted(context),
          iconSize: 19,
        ),
    ],
  );
}

class _Excerpt extends StatefulWidget {
  const _Excerpt({
    required this.original,
    required this.quote,
    required this.draft,
  });
  final String original, draft;
  final bool quote;

  @override
  State<_Excerpt> createState() => _ExcerptState();
}

class _ExcerptState extends State<_Excerpt> {
  late String text = widget.original;

  String get excerpt {
    if (!widget.quote) return text;
    final lines = text.trim().split(RegExp(r'\r\n?|\n|\u2028|\u2029'));
    return '> 引用之前的回答\n${lines.map((line) => '> $line').join('\n')}\n\n';
  }

  @override
  Widget build(BuildContext context) {
    final prefix = widget.draft.isEmpty ? '' : '${widget.draft}\n\n';
    final tooLong = prefix.length + excerpt.length > 8000;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.quote ? '引用回答' : '重新编辑问题'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            prefix.isEmpty ? '可以删改内容，放入草稿后再核对发送。' : '会追加到已有草稿，原消息保持不变。',
            style: TextStyle(color: muted(context), fontSize: 14),
          ),
          const SizedBox(height: 14),
          TextFormField(
            initialValue: widget.original,
            onChanged: (s) => setState(() => text = s),
            autocorrect: false,
            enableIMEPersonalizedLearning: false,
            minLines: 2,
            maxLines: 6,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              labelText: widget.quote ? '引用片段' : '问题内容',
              errorText: tooLong ? '合并后超过 8000 字，请精简' : null,
              errorMaxLines: 2,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: tooLong || text.trim().isEmpty
              ? null
              : () {
                  final latest = prefix + excerpt;
                  if (latest.length <= 8000 && text.trim().isNotEmpty) {
                    Navigator.pop(context, latest);
                  }
                },
          child: Text(prefix.isEmpty ? '放入草稿' : '追加到草稿'),
        ),
      ],
    );
  }
}
