import 'dart:async';

import 'package:flutter/material.dart';

import '../services/study_context.dart';
import 'design.dart';

typedef _Hit = ({int turn, bool question, String text, int start, int end});

/// Return only a user-selected piece of an already completed turn.
/// No archive access or automatic action from the search route.
Future<String?> findChatMessage(
  BuildContext context,
  List<StudyTurn> pairs,
  int room,
) {
  return Navigator.of(context).push<String>(
    MaterialPageRoute(builder: (_) => _Search(List.unmodifiable(pairs), room)),
  );
}

class _Search extends StatefulWidget {
  const _Search(this.pairs, this.room);
  final List<StudyTurn> pairs;
  final int room;

  @override
  State<_Search> createState() => _SearchState();
}

class _SearchState extends State<_Search> {
  Timer? delay;
  final query = TextEditingController();
  final hits = <_Hit>[];
  int role = 0;
  bool more = false;
  bool loading = false;

  @override
  void dispose() {
    delay?.cancel();
    query.dispose();
    super.dispose();
  }

  void start(String value) {
    delay?.cancel();
    hits.clear();
    more = false;
    final needle = value.trim();
    setState(() => loading = needle.isNotEmpty);
    if (!loading) return;
    final pattern = RegExp(
      RegExp.escape(needle),
      caseSensitive: false,
      unicode: true,
    );
    var index = 0;
    void scan() {
      final timer = Stopwatch()..start();
      while (index < widget.pairs.length && !more) {
        final pair = widget.pairs[index];
        for (final isQuestion in [true, false]) {
          if (role != 0 && isQuestion != (role == 1)) continue;
          final text = isQuestion ? pair.question : pair.answer;
          final match = pattern.firstMatch(text);
          if (match == null) continue;
          if (hits.length >= 100) {
            more = true;
            break;
          }
          hits.add((
            turn: widget.pairs.length - index,
            question: isQuestion,
            text: text,
            start: match.start,
            end: match.end,
          ));
        }
        index++;
        if (timer.elapsedMilliseconds >= 5) break;
      }
      setState(() => loading = index < widget.pairs.length && !more);
      if (loading) delay = Timer(const Duration(milliseconds: 16), scan);
    }

    delay = Timer(const Duration(milliseconds: 160), scan);
  }

  String label(_Hit hit) => '第 ${hit.turn} 轮 · ${hit.question ? "提问" : "回答"}';

  Widget sample(_Hit hit) {
    var start = (hit.start - 22).clamp(0, hit.start);
    var end = (hit.end + 64).clamp(hit.end, hit.text.length);
    bool low(int at) => hit.text.codeUnitAt(at) & 0xfc00 == 0xdc00;
    if (start > 0 && low(start)) start--;
    if (end < hit.text.length && low(end)) end++;
    final left = hit.text
        .substring(start, hit.start)
        .replaceAll(RegExp(r'\s+'), ' ');
    final right = hit.text
        .substring(hit.end, end)
        .replaceAll(RegExp(r'\s+'), ' ');
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '${start == 0 ? "" : "…"}$left'),
          TextSpan(
            text: hit.text.substring(hit.start, hit.end),
            style: TextStyle(
              color: accent(context),
              fontWeight: FontWeight.bold,
            ),
          ),
          TextSpan(text: '$right${end == hit.text.length ? "" : "…"}'),
        ],
      ),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }

  Future<void> view(_Hit hit) async {
    FocusScope.of(context).unfocus();
    final text = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => _Source(hit, label(hit), widget.room)),
    );
    if (mounted && text != null && ModalRoute.isCurrentOf(context) == true) {
      Navigator.pop(context, text);
    }
  }

  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(title: const Text('查找当前对话')),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: query,
              autofocus: true,
              maxLength: 100,
              autocorrect: false,
              enableIMEPersonalizedLearning: false,
              onChanged: start,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: '输入要查找的文字',
                counterText: '',
                suffixIcon: query.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清除查找',
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          query.clear();
                          start('');
                        },
                      ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: [
                for (final (i, name) in const ['全部', '提问', '回答'].indexed)
                  ChoiceChip(
                    label: Text(name),
                    selected: role == i,
                    onSelected: (_) {
                      role = i;
                      start(query.text);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              query.text.trim().isEmpty
                  ? '仅在本机查找当前对话已完成的问答'
                  : loading
                  ? '正在查找…'
                  : more
                  ? '只显示最近 100 条，请缩短搜索范围'
                  : hits.isEmpty
                  ? '没有找到匹配的消息'
                  : '找到 ${hits.length} 条消息',
              style: TextStyle(color: muted(c), fontSize: 13),
            ),
            Expanded(
              child: ListView.separated(
                key: ValueKey((query.text, role)),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: hits.length,
                separatorBuilder: (_, _) => Divider(color: line(c)),
                itemBuilder: (_, i) {
                  final hit = hits[i];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      label(hit),
                      style: TextStyle(fontSize: 13, color: muted(c)),
                    ),
                    subtitle: sample(hit),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => view(hit),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Source extends StatefulWidget {
  const _Source(this.hit, this.label, this.room);
  final _Hit hit;
  final String label;
  final int room;

  @override
  State<_Source> createState() => _SourceState();
}

class _SourceState extends State<_Source> {
  late final editor = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.hit.text,
      selection: TextSelection(
        baseOffset: widget.hit.start,
        extentOffset: widget.hit.end,
      ),
    ),
  )..addListener(changed);

  void changed() => setState(() {});

  @override
  void dispose() {
    editor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final selection = editor.selection;
    final part = selection.isValid
        ? selection.textInside(editor.text).trim()
        : '';
    final quote =
        '> ${widget.label}\n> ${part.replaceAll(RegExp(r"\r\n?|\n|\u2028|\u2029"), "\n> ")}';
    final fits = quote.length <= widget.room;
    return Scaffold(
      appBar: AppBar(title: Text(widget.label)),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: TextField(
                  controller: editor,
                  readOnly: true,
                  autofocus: true,
                  minLines: null,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  style: TextStyle(fontSize: 16, height: 1.6, color: ink(c)),
                  decoration: const InputDecoration(border: InputBorder.none),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                !fits ? '草稿空间不足，请缩短选区。' : '长按调整选区，引用只会追加到当前草稿。',
                style: TextStyle(color: muted(c)),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: part.isEmpty || !fits
                    ? null
                    : () {
                        if (selection == editor.selection) {
                          Navigator.pop(context, quote);
                        }
                      },
                icon: const Icon(Icons.format_quote_rounded),
                label: const Text('引用选中文字'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
