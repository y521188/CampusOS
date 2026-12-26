import 'package:flutter/material.dart';

import 'design.dart';

/// Local draft, independent of the approved request and its retry editor.
class NextQuestion extends StatefulWidget {
  const NextQuestion({
    required this.initial,
    required this.streaming,
    required this.original,
    required this.save,
    required this.discard,
    required this.insert,
    super.key,
  });

  final String initial;
  final bool streaming;
  final TextEditingController original;
  final ValueChanged<String> save;
  final VoidCallback discard;
  final VoidCallback insert;

  @override
  State<NextQuestion> createState() => _NextQuestionState();
}

class _NextQuestionState extends State<NextQuestion> {
  late final editor = TextEditingController(text: widget.initial);
  bool editing = false;

  @override
  void dispose() {
    editor.dispose();
    super.dispose();
  }

  void clear() {
    editor.clear();
    widget.discard();
    setState(() => editing = false);
  }

  @override
  Widget build(BuildContext c) {
    if (!editing && editor.text.trim().isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          icon: const Icon(Icons.edit_note_rounded),
          label: const Text('先写下一条'),
          onPressed: () => setState(() => editing = true),
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      decoration: BoxDecoration(
        color: Theme.of(c).colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: editing
                ? TextField(
                    autofocus: true,
                    controller: editor,
                    onChanged: widget.save,
                    autocorrect: false,
                    enableIMEPersonalizedLearning: false,
                    minLines: 1,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: '下一问',
                      helperText: '仅本次暂存，不自动发送',
                      helperMaxLines: 2,
                      border: InputBorder.none,
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('下一问 · 未发送', style: TextStyle(color: accent(c))),
                      Text(
                        editor.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
          ),
          if (!editing && !widget.streaming)
            ValueListenableBuilder(
              valueListenable: widget.original,
              builder: (_, value, _) => IconButton(
                tooltip: value.text.isEmpty ? '填入草稿' : '仅能填入空草稿',
                onPressed: value.text.isEmpty ? widget.insert : null,
                icon: const Icon(Icons.south_rounded, size: 19),
              ),
            ),
          IconButton(
            tooltip: editing ? '收起下一问' : '编辑下一问',
            onPressed: () {
              if (editing && editor.text.trim().isEmpty) return clear();
              setState(() => editing = !editing);
            },
            icon: Icon(
              editing ? Icons.check_rounded : Icons.edit_outlined,
              size: 19,
            ),
          ),
          IconButton(
            tooltip: '撤回下一问',
            onPressed: clear,
            icon: const Icon(Icons.close_rounded, size: 19),
          ),
        ],
      ),
    );
  }
}
