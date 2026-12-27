import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:val_highlight/languages/all.dart' show allLanguagesRegistry;
import 'package:val_highlight_flutter/val_highlight_flutter.dart' show CodeView;
import 'package:val_latex_flutter/val_latex_flutter.dart'
    show Math, MathOverflow;

import 'design.dart';

/// Only the model's answer is formatted. The caller keeps the original string.
class AnswerBody extends StatefulWidget {
  const AnswerBody(this.source, {super.key});
  final String source;

  @override
  State<AnswerBody> createState() => _AnswerBodyState();
}

class _AnswerBodyState extends State<AnswerBody> {
  Timer? _frame;
  late List<md.Node> _nodes = _parse();

  List<md.Node> _parse() {
    final source = widget.source;
    if (source.length <= 64000 &&
        !RegExp(r'(?:>\s*){20}|[\[*_`~]{100}').hasMatch(source)) {
      try {
        final doc = md.Document(
          encodeHtml: false,
          blockSyntaxes: const [md.TableSyntax()],
          inlineSyntaxes: [_Formula(), md.StrikethroughSyntax()],
        );
        final nodes = doc.parse(source);
        var remaining = 1800;
        bool fits(md.Node node, [int depth = 0]) =>
            --remaining >= 0 &&
            depth < 18 &&
            (node is! md.Element ||
                (node.children ?? []).every((n) => fits(n, depth + 1)));
        if (nodes.isNotEmpty && nodes.every(fits)) return nodes;
      } on StackOverflowError {
        // Very deeply nested Markdown can exhaust the recursive parser.
      } on Exception {
        // Malformed model output is still readable as text.
      }
    }
    return [md.Text(source)];
  }

  @override
  void didUpdateWidget(AnswerBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source == widget.source) return;
    if (!widget.source.startsWith(oldWidget.source)) {
      _frame?.cancel();
      _frame = null;
      _nodes = _parse();
      return;
    }
    // Coalesce consecutive stream chunks, including the final partial batch.
    _frame ??= Timer(const Duration(milliseconds: 64), () {
      _frame = null;
      setState(() => _nodes = _parse());
    });
  }

  @override
  void dispose() {
    _frame?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SelectionArea(
    child: DefaultTextStyle.merge(
      style: TextStyle(color: ink(context), fontSize: 16, height: 1.6),
      child: _Layout(context).blocks(_nodes),
    ),
  );
}

// Inline syntax runs before Markdown escapes, and never inside code spans/fences.
class _Formula extends md.InlineSyntax {
  _Formula()
    : super(
        r'\$\$([\s\S]+?)\$\$|\\\[([\s\S]+?)\\\]|'
        r'\\\((.+?)\\\)|(?<!\$)\$(?![\s$])([^$\n]+?)(?<!\s)\$(?![\d$])|'
        r'\\[\[(]',
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final formula = match[1] ?? match[2] ?? match[3] ?? match[4];
    if (formula == null ||
        formula.length > 1500 ||
        formula.trim().isEmpty ||
        RegExp(r'\\(?:def|gdef|edef|newcommand|renewcommand|let)\b')
            .hasMatch(formula) ||
        '{'.allMatches(formula).length > 80) {
      parser.addNode(md.Text(match[0]!));
    } else {
      final display = match[1] != null || match[2] != null;
      parser.addNode(md.Element.text(display ? 'display' : 'math', formula));
    }
    return true;
  }
}

class _Layout {
  _Layout(this.context);
  final BuildContext context;

  Widget blocks(List<md.Node> nodes) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: 12,
    children: [for (final node in nodes) _block(node)],
  );

  Widget _block(md.Node node) {
    if (node is! md.Element) return Text(node.textContent);
    final children = node.children ?? const <md.Node>[];
    switch (node.tag) {
      case 'pre':
        final code = children.first as md.Element;
        final label = code.attributes['class']?.replaceFirst('language-', '');
        final raw = code.textContent;
        return _Code(
          label ?? '',
          raw.endsWith('\n') ? raw.substring(0, raw.length - 1) : raw,
        );
      case 'table':
        return _table(children.cast<md.Element>());
      case 'hr':
        return Divider(color: line(context), height: 8);
      case 'blockquote':
        return Container(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(width: 3, color: accent(context))),
          ),
          padding: const EdgeInsets.only(left: 12),
          child: blocks(children),
        );
      case 'ul':
      case 'ol':
        final first = int.tryParse(node.attributes['start'] ?? '') ?? 1;
        return Column(
          spacing: 6,
          children: [
            for (final (i, item) in children.indexed)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    node.tag == 'ul' ? '•  ' : '${first + i}.  ',
                    style: TextStyle(color: muted(context)),
                  ),
                  Expanded(child: _paragraph((item as md.Element).children!)),
                ],
              ),
          ],
        );
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        return Text.rich(
          _inline(node),
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: switch (node.tag) {
              'h1' => 22,
              'h2' => 20,
              _ => 17,
            },
            height: 1.35,
          ),
        );
      default:
        return _paragraph(children);
    }
  }

  // Split block math out of prose, including when both share one paragraph.
  Widget _paragraph(List<md.Node> children) {
    final chunks = <Widget>[];
    final spans = <InlineSpan>[];
    void flush() {
      if (spans.isEmpty) return;
      chunks.add(Text.rich(TextSpan(children: spans.toList())));
      spans.clear();
    }

    for (final child in children) {
      if (child is md.Element &&
          const {
            'display',
            'p',
            'ul',
            'ol',
            'pre',
            'blockquote',
            'table',
          }.contains(child.tag)) {
        flush();
        chunks.add(child.tag == 'display' ? _math(child, true) : _block(child));
      } else {
        spans.add(_inline(child));
      }
    }
    flush();
    if (chunks.length == 1) return chunks.single;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: chunks,
    );
  }

  Widget _math(md.Element node, bool display, {bool inTable = false}) =>
      Math.tex(
        node.textContent.trim(),
        displayMode: display,
        // The table already scrolls and needs the natural width of its cells.
        overflow: inTable ? MathOverflow.visible : MathOverflow.scroll,
        textStyle: TextStyle(fontSize: display ? 20 : 17, color: ink(context)),
        onError: (_, _) => Text(node.textContent),
      );

  InlineSpan _inline(md.Node node, {bool inTable = false}) {
    if (node is! md.Element) return TextSpan(text: node.textContent);
    switch (node.tag) {
      case 'math':
      case 'display':
        return WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: _math(node, false, inTable: inTable),
        );
      case 'br':
        return const TextSpan(text: '\n');
      case 'img':
        // Never resolve URLs or automatically fetch remote model content.
        return TextSpan(text: node.attributes['alt'] ?? '图片');
      case 'a':
        final label = node.textContent;
        final url = node.attributes['href'];
        return TextSpan(
          text: url == null || label == url ? label : '$label ($url)',
        );
    }
    final style = switch (node.tag) {
      'strong' || 'th' => const TextStyle(fontWeight: FontWeight.bold),
      'em' => const TextStyle(fontStyle: FontStyle.italic),
      'del' => const TextStyle(decoration: TextDecoration.lineThrough),
      'code' => TextStyle(
        fontFamily: 'monospace',
        fontSize: 14,
        backgroundColor: line(context),
      ),
      _ => null,
    };
    return TextSpan(
      style: style,
      children: node.children
          ?.map((e) => _inline(e, inTable: inTable))
          .toList(),
    );
  }

  Widget _table(List<md.Element> groups) {
    final border = BorderSide(color: line(context));
    return LayoutBuilder(
      builder: (_, box) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: box.maxWidth),
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(flex: 1),
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            border: TableBorder(bottom: border, horizontalInside: border),
            children: [
              for (final group in groups)
                for (final row in group.children!.cast<md.Element>())
                  TableRow(
                    decoration: group.tag == 'thead'
                        ? BoxDecoration(color: line(context))
                        : null,
                    children: [
                      for (final cell in row.children!.cast<md.Element>())
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          child: Text.rich(
                            _inline(cell, inTable: true),
                            textAlign: switch (cell.attributes['align']) {
                              'center' => TextAlign.center,
                              'right' => TextAlign.right,
                              _ => TextAlign.left,
                            },
                            style: const TextStyle(fontSize: 15),
                          ),
                        ),
                    ],
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Code extends StatelessWidget {
  const _Code(this.language, this.source);
  final String language;
  final String source;
  static final _languages = allLanguagesRegistry();

  Future<void> _copy(BuildContext context) async {
    var message = '代码已复制';
    try {
      await Clipboard.setData(ClipboardData(text: source));
    } on PlatformException {
      message = '复制失败，请长按选择代码';
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: line(context)),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ColoredBox(
          color: line(context),
          child: Row(
            children: [
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  language.isEmpty ? '代码' : language,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                tooltip: '复制代码',
                icon: const Icon(Icons.copy_rounded, size: 18),
                onPressed: source.isEmpty ? null : () => _copy(context),
              ),
            ],
          ),
        ),
        CodeView(
          source,
          language: source.length > 8000 ? null : _languages.resolve(language),
          padding: const EdgeInsets.all(14),
          textStyle: const TextStyle(fontSize: 14, height: 1.55),
        ),
      ],
    ),
  );
}
