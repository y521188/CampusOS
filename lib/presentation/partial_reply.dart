import 'package:flutter/material.dart';

import 'design.dart';

class QuestionBubble extends StatelessWidget {
  const QuestionBubble(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext c) => Align(
    alignment: Alignment.centerRight,
    child: Container(
      margin: const EdgeInsets.only(left: 36),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Theme.of(c).colorScheme.secondaryContainer,
        borderRadius: const BorderRadius.all(Radius.circular(18))
            .copyWith(bottomRight: const Radius.circular(5)),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 16, height: 1.5, color: ink(c)),
      ),
    ),
  );
}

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
  Widget build(BuildContext context) {
    if (itemCount == 0 && latest == null) {
      return LayoutBuilder(
        builder: (c, box) {
          if (box.maxHeight < MediaQuery.textScalerOf(c).scale(174)) {
            return const SizedBox.shrink();
          }
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Mark(52),
                const SizedBox(height: 14),
                Text(
                  '从一个问题开始',
                  style: Theme.of(c).textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Text(
                  '点左下角的加号添加文档或选择工具',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted(c), height: 1.55),
                ),
              ],
            ),
          );
        },
      );
    }
    return ListView.builder(
      reverse: true,
      itemCount: itemCount + (latest == null ? 0 : 1),
      itemBuilder: latest == null
          ? itemBuilder
          : (c, i) => i == 0 ? latest! : itemBuilder(c, i - 1),
    );
  }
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
          QuestionBubble(draft.question),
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
