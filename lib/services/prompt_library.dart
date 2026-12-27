import 'dart:convert';

/// Plain draft text. Never an executable command, model role or permission.
final class SavedPrompt {
  const SavedPrompt._(this.name, this.text);
  final String name, text;
}

/// Own one instance per open picker in a single provider/model/account.
/// The host closes it when the picker or its selection is retired.
final class PromptLibrary {
  PromptLibrary(this._exchange);
  final Future<Map<Object?, Object?>?> Function(String?, List<int>?) _exchange;
  static const maxItems = 32, maxName = 32, maxText = 1600;
  static const _maxBytes = 320 * 1024;
  static final _name = RegExp(r'^[\p{L}\p{N}][\p{L}\p{N} _-]*$', unicode: true);
  static final _private = RegExp(
    r'https?://|(?:cookie|password|secret|token|密码|密钥|验证码|学号|authorization|api[_ -]?key)\s*[:=：]|(?:bearer|basic)\s+\S+|[\w.-]+@[\w.-]+\.\w+|1[3-9]\d{9}|sk-[\w-]{8,}|[\w+/=-]{32,}|[\x00-\x08\x0b-\x1f\x7f-\x9f\u200b-\u200f\u2028-\u202e\u2060-\u206f\ufeff\ufffd]',
    caseSensitive: false,
  );
  static bool validName(String name) {
    final n = name.trim();
    return n.length <= maxName && _name.hasMatch(n) && !_private.hasMatch(name);
  }

  static bool validText(String text) =>
      text.length <= maxText &&
      text.trim().isNotEmpty &&
      !_private.hasMatch(text) &&
      !text.runes.any((c) => c >= 0xd800 && c <= 0xdfff);

  List<SavedPrompt> _items = const [];
  List<SavedPrompt> get items => _items;
  String? _revision;
  bool _closed = false, _busy = false;

  void _clear() {
    _revision = null;
    _items = const [];
  }

  void close() {
    _closed = true;
    _clear();
  }

  List<SavedPrompt> search(String query) {
    final q = query.trim().replaceFirst(RegExp(r'^/'), '').toLowerCase();
    if (q.isEmpty) return items;
    final prefix = <SavedPrompt>[],
        name = <SavedPrompt>[],
        body = <SavedPrompt>[];
    for (final p in items) {
      final n = p.name.toLowerCase();
      if (n.startsWith(q)) {
        prefix.add(p);
      } else if (n.contains(q)) {
        name.add(p);
      } else if (p.text.toLowerCase().contains(q)) {
        body.add(p);
      }
    }
    return List.unmodifiable([...prefix, ...name, ...body]);
  }

  static void _check(List<SavedPrompt> prompts) {
    if (prompts.length > maxItems) throw const FormatException('指令数量已达上限');
    final names = <String>{};
    for (final p in prompts) {
      if (!validName(p.name) || !validText(p.text) || p.name.trim() != p.name) {
        throw const FormatException('请检查指令名称、正文与隐私内容');
      }
      if (!names.add(p.name.toLowerCase())) throw const FormatException('名称重复');
    }
  }

  static String _encode(List<SavedPrompt> prompts) => jsonEncode({
    'version': 1,
    'items': [
      for (final p in prompts) {'name': p.name, 'text': p.text},
    ],
  });

  static bool _revisionOk(Object? revision) =>
      revision is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(revision);

  Future<T> _run<T>(Future<T> Function() action) async {
    if (_busy || _closed) throw StateError('当前指令库不可用');
    _busy = true;
    try {
      final result = await action();
      if (_closed) throw StateError('已关闭');
      return result;
    } catch (_) {
      // Never display transport diagnostics or write after a stale/ambiguous save.
      _clear();
      throw StateError('请重新读取本机指令');
    } finally {
      _busy = false;
    }
  }

  Future<void> load() => _run(() async {
    _clear();
    final response = (await _exchange(null, null))!;
    final revision = response['revision'];
    if (revision == '' && response.length == 1 && !_closed) {
      _revision = '';
      return;
    }
    final bytes = response['data'] as List<int>;
    if (_closed || !_revisionOk(revision) || bytes.length > _maxBytes) {
      throw StateError('读取失败');
    }
    final source = utf8.decode(bytes);
    final data = jsonDecode(source) as Map;
    final rows = data['items'] as List;
    if (rows.length > maxItems) throw StateError('过多');
    final prompts = [
      for (final row in rows) SavedPrompt._(row['name'], row['text']),
    ];
    _check(prompts);
    // Reject future formats, duplicate keys, injected fields and corrupt bytes.
    if (_encode(prompts) != source) throw StateError('格式不兼容');
    _revision = revision as String;
    _items = List.unmodifiable(prompts);
  });

  void _require(SavedPrompt item) {
    if (!items.contains(item)) throw StateError('所选指令已变化');
  }

  Future<String> readForDraft(SavedPrompt item) => _run(() async {
    _require(item);
    final response = (await _exchange(null, null))!;
    final bytes = response['data'] as List<int>;
    if (_closed ||
        response['revision'] != _revision ||
        bytes.length > _maxBytes ||
        utf8.decode(bytes) != _encode(items)) {
      throw StateError('所选指令已变化');
    }
    return item.text;
  });

  Future<void> create(String name, String text) async {
    if (!validName(name)) throw const FormatException('请检查名称');
    await _save([...items, SavedPrompt._(name.trim(), text)]);
  }

  Future<void> edit(SavedPrompt item, String name, String text) async {
    _require(item);
    if (!validName(name)) throw const FormatException('请检查名称');
    await _save([
      for (final old in items)
        if (old == item) SavedPrompt._(name.trim(), text) else old,
    ]);
  }

  Future<void> remove(SavedPrompt item) async {
    _require(item);
    await _save(items.where((p) => p != item).toList());
  }

  Future<void> _save(List<SavedPrompt> next) {
    _check(next);
    return _run(() async {
      final previous = _revision!;
      final result = await _exchange(previous, utf8.encode(_encode(next)));
      final revision = result?['revision'];
      if (_closed || !_revisionOk(revision) || revision == previous) {
        throw StateError('写入失败');
      }
      _revision = revision as String;
      // References from a previous revision cannot edit the new snapshot.
      _items = List.unmodifiable(
        next.map((p) => SavedPrompt._(p.name, p.text)),
      );
    });
  }
}
