import 'package:flutter/material.dart';

import 'design.dart';
import 'glyph.dart';
import 'model_picker.dart';

class ProviderMark extends StatelessWidget {
  const ProviderMark(this.id, this.name, {this.active = false, super.key});
  final String id;
  final String name;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Container(
        alignment: Alignment.center,
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(
            color: active
                ? accent(context).withValues(alpha: .38)
                : scheme.outlineVariant,
          ),
          borderRadius: BorderRadius.circular(11),
        ),
        child: brandLogo(
          id,
          Text(
            name.characters.first.toUpperCase(),
            style: rowTitle.copyWith(color: const Color(0xff182235)),
          ),
        ),
      ),
    );
  }
}

class ModelProviders extends StatefulWidget {
  const ModelProviders({
    required this.providers,
    required this.labels,
    required this.selected,
    required this.directory,
    required this.onSelect,
    super.key,
  });
  final List<String> providers;
  final Map<String, String> labels;
  final String selected;
  final bool directory;
  final ValueChanged<String> onSelect;

  @override
  State<ModelProviders> createState() => _ModelProvidersState();
}

class _ModelProvidersState extends State<ModelProviders> {
  final search = TextEditingController();

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = search.text.trim().toLowerCase();
    final groups = <String, List<String>>{};
    for (final id in widget.providers) {
      final name = widget.labels[id]!;
      if (!'$id $name'.toLowerCase().contains(query)) continue;
      final available = widget.directory && ModelPicker.supported.contains(id);
      (groups[available ? '可获取模型' : '手动填写模型 ID'] ??= []).add(id);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: TextField(
            controller: search,
            autocorrect: false,
            enableIMEPersonalizedLearning: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              prefixIcon: const Glyph(Icons.search_rounded),
              hintText: '搜索服务商',
              filled: true,
              fillColor: Theme.of(context).colorScheme.surfaceContainer,
              border: OutlineInputBorder(
                borderSide: BorderSide.none,
                borderRadius: BorderRadius.circular(16),
              ),
              suffixIcon: search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空搜索',
                      onPressed: () => setState(search.clear),
                      icon: const Glyph(Icons.close_rounded),
                    ),
            ),
          ),
        ),
        Expanded(
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
            children: [
              if (groups.isEmpty) const ListTile(title: Text('没有匹配的服务商')),
              for (final group in groups.entries) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 16, 10, 8),
                  child: Text(
                    group.key,
                    style: Theme.of(context).textTheme.labelLarge
                        ?.copyWith(color: muted(context)),
                  ),
                ),
                for (final id in group.value) providerRow(context, id),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget providerRow(BuildContext c, String id) {
    final selected = id == widget.selected;
    final name = widget.labels[id]!;
    return Material(
      color: selected
          ? Theme.of(c).colorScheme.secondaryContainer
          : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 10),
        minTileHeight: 60,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        selected: selected,
        leading: ProviderMark(id, name, active: selected),
        title: Text(name),
        trailing: selected ? const Glyph(Icons.check_rounded) : null,
        onTap: () => widget.onSelect(id),
      ),
    );
  }
}
