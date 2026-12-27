import 'package:flutter/material.dart';

import 'design.dart';

class ReplyList extends StatelessWidget {
  const ReplyList({
    required this.latest,
    required this.itemCount,
    required this.itemBuilder,
    super.key,
  });
  final Widget? latest;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) => ListView.builder(
    reverse: true,
    itemCount: itemCount + (latest == null ? 0 : 1),
    itemBuilder: latest == null
        ? itemBuilder
        : (c, i) => i == 0 ? latest! : itemBuilder(c, i - 1),
  );
}

class ReplyDraft {
  ReplyDraft(this.question);
  final String question;
  final answer = ValueNotifier('');
  String? status;
}

class PartialReply extends StatelessWidget {
  const PartialReply(this.draft, this.input, {this.retry, super.key});
  final ReplyDraft draft;
  final TextEditingController input;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) {
    final status = draft.status;
    final mutedStyle = TextStyle(color: muted(context), height: 1.45);
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            draft.question,
            textAlign: TextAlign.end,
            style: TextStyle(color: accent(context)),
          ),
          const SizedBox(height: 14),
          ValueListenableBuilder(
            valueListenable: draft.answer,
            builder: (_, text, _) => text.isEmpty
                ? const SizedBox.shrink()
                : SelectableText(text, style: const TextStyle(height: 1.55)),
          ),
          if (status != null) ...[
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(status, style: rowTitle),
                ),
                if (retry != null)
                  ValueListenableBuilder(
                    valueListenable: input,
                    builder: (_, value, _) => TextButton.icon(
                      onPressed: value.text.trim().isEmpty ? null : retry,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('重新核对发送'),
                    ),
                  ),
              ],
            ),
            Text('本轮不会带入后续对话。可编辑下方草稿再发，已发出的请求仍可能计费。', style: mutedStyle),
          ],
        ],
      ),
    );
  }
}
