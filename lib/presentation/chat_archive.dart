import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design.dart';

/// Public question/answer pairs only. No drafts, thought traces or media.
class ArchivedChat {
  ArchivedChat({
    required this.id,
    required this.effort,
    this.useNotes = true,
    this.title,
    required List<String> turns,
  }) : turns = List.unmodifiable(turns);
  final String id, effort;
  final String? title;
  final bool useNotes;
  final List<String> turns;

  Map<String, Object> _data() => {
    'id': id,
    'effort': effort,
    'turns': turns,
    'useNotes': useNotes,
    'title': ?title,
  };

  factory ArchivedChat._read(Map data) => ArchivedChat(
    id: data['id'] as String,
    effort: data['effort'] as String,
    title: data['title'] as String?,
    useNotes: data['useNotes'] as bool? ?? true,
    turns: (data['turns'] as List).cast<String>(),
  );
}

/// Standalone management route and client for the native chat-archive bridge.
/// The chat host supplies completed turns and owns the entry point.
class LocalArchive {
  LocalArchive(String provider, this.model, String? account)
    : _scope = {'provider': provider, 'model': model, 'account': account};
  static const _channel = MethodChannel('org.campusos/chat-archive');
  final Map<String, String?> _scope;
  final String model;
  List<ArchivedChat> _chats = const [];
  List<String> _notes = const [];
  List<String> get notes => _notes;
  String? _revision;
  final _forgotten = <String>{};
  Future<void> _tail = Future.value();

  // Preserve operation order even if a save races with editing memory.
  Future<T> _serial<T>(Future<T> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Map> _invoke(String operation, [Map fields = const {}]) async {
    final result = await _channel
        .invokeMapMethod(operation, {..._scope, ...fields})
        .timeout(const Duration(seconds: 15));
    if (result == null || result['revision'] is! String) {
      throw const FormatException('归档不可用');
    }
    return result;
  }

  static final _blocked = RegExp(
    r'https?://|cookie\s*[:=]|bearer\s+|(?:password|token|密码|密钥)\s*[:=：]|(?<![\w.-])[\w.-]+@[\w.-]+\.\w+|1[3-9]\d{9}|sk-[\w-]{10,}|[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]',
    caseSensitive: false,
  );

  static void _check(List<ArchivedChat> chats, List<String> notes) {
    final ids = <String>{};
    var units = 0;
    if (chats.length > 500 ||
        notes.length > 12 ||
        notes.any(
          (n) => n.trim().isEmpty || n.length > 120 || _blocked.hasMatch(n),
        )) {
      throw const FormatException('请检查历史和记忆容量');
    }
    for (final item in chats) {
      for (final turn in item.turns) {
        units += turn.length;
        if (units > 4 * 1024 * 1024) throw StateError('本模型历史容量已满');
      }
      if (item.id.isEmpty ||
          item.id.length > 128 ||
          !ids.add(item.id) ||
          !const {'none', 'low', 'high', 'max'}.contains(item.effort) ||
          item.turns.isEmpty ||
          item.turns.length.isOdd ||
          item.turns.any((t) => t.trim().isEmpty)) {
        throw const FormatException('历史记录不完整');
      }
    }
  }

  Future<List<ArchivedChat>> load() => _serial(() async {
    _revision = null;
    _notes = const [];
    final result = await _invoke('load');
    final bytes = result['data'] as Uint8List?;
    List<ArchivedChat> chats = const [];
    List<String> notes = const [];
    if (bytes != null) {
      final data = jsonDecode(utf8.decode(bytes)) as Map;
      if (data['version'] != 1) throw const FormatException('不支持的归档版本');
      chats = List.unmodifiable(
        (data['chats'] as List).cast<Map>().map(ArchivedChat._read),
      );
      notes = List<String>.unmodifiable(data['notes'] as List);
      _check(chats, notes);
    } else if (result['revision'] != '') {
      throw const FormatException('归档缺少内容');
    }
    _revision = result['revision'] as String;
    _notes = notes;
    _replace(chats);
    return _chats;
  });

  void _replace(List<ArchivedChat> chats) {
    // A refresh can observe a deletion by a different client.
    final ids = chats.map((c) => c.id).toSet();
    _forgotten.addAll(_chats.map((c) => c.id).where((id) => !ids.contains(id)));
    _chats = List.unmodifiable(chats);
  }

  Future<void> save(List<ArchivedChat> chats) {
    final snapshot = List<ArchivedChat>.unmodifiable(chats);
    return _serial(() {
      // A pending full-list save must not undo a confirmed deletion.
      if (snapshot.any((chat) => _forgotten.contains(chat.id))) {
        throw StateError('对话已删除');
      }
      return _write(snapshot, _notes);
    });
  }

  // Over-capacity in-memory changes must not block deleting saved records.
  Future<void> forget(String id) => _serial(() async {
    if (_revision == null) throw StateError('请先读取历史');
    if (_chats.any((item) => item.id == id)) {
      await _write(_chats.where((item) => item.id != id).toList(), _notes);
    }
    _forgotten.add(id);
  });

  Future<void> _write(List<ArchivedChat> chats, List<String> notes) async {
    if (_revision == null) throw StateError('请先读取历史');
    _check(chats, notes);
    final data = utf8.encode(
      jsonEncode({
        'version': 1,
        'notes': notes,
        'chats': [for (final item in chats) item._data()],
      }),
    );
    if (data.length > 4 * 1024 * 1024) throw StateError('本模型历史容量已满');
    final result = await _invoke('save', {'revision': _revision, 'data': data});
    _revision = result['revision'] as String;
    _replace(chats);
    _notes = List.unmodifiable(notes);
  }

  Future<String?> manage(
    BuildContext context,
    List<ArchivedChat> chats, {
    required Future<void> Function(String id) onDelete,
  }) async {
    if (_revision == null) await load();
    if (!context.mounted) return null;
    final entries = chats.where((c) => !_forgotten.contains(c.id)).toList();
    return Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => _Manager(this, entries, onDelete)),
    );
  }
}

class _Manager extends StatefulWidget {
  const _Manager(this.archive, this.chats, this.onDelete);
  final LocalArchive archive;
  final List<ArchivedChat> chats;
  final Future<void> Function(String id) onDelete;

  @override
  State<_Manager> createState() => _ManagerState();
}

class _ManagerState extends State<_Manager> {
  final editor = TextEditingController();
  late final entries = widget.chats;
  LocalArchive get store => widget.archive;
  String query = '';
  bool busy = false;

  @override
  void dispose() {
    editor.dispose();
    super.dispose();
  }

  void notify(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> apply(Future<void> Function() action) async {
    if (busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) notify('未能写入本机，请检查存储空间或重新载入。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove({ArchivedChat? chat, String? note}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(chat == null ? '删除这条记忆？' : '删除这段对话？'),
        content: Text(
          chat == null
              ? '后续不再附带这条记忆。已发送的消息不会改变。'
              : '将删除此对话的本机记录，无法撤销。单独添加的记忆会保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(c).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    await apply(() async {
      if (chat != null) {
        // Only notify the host after persistence succeeds.
        await store.forget(chat.id);
        entries.remove(chat);
        await widget.onDelete(chat.id);
      } else {
        await store._serial(
          () => store._write(store._chats, [...store.notes]..remove(note)),
        );
      }
    });
  }

  Future<void> add() async {
    final value = editor.text.trim();
    if (value.isEmpty) return;
    if (store.notes.length >= 12) {
      notify('最多保留 12 条记忆，请先删除一条。');
    } else if (value.length > 120 || LocalArchive._blocked.hasMatch(value)) {
      notify('请用不超过 120 个字符的简单文字，避免链接、联系方式或密钥。');
    } else if (store.notes.contains(value)) {
      notify('已有相同记忆。');
    } else {
      await apply(() async {
        await store._serial(
          () => store._write(store._chats, [...store.notes, value]),
        );
        if (mounted) editor.clear();
      });
    }
  }

  Widget history(BuildContext c) {
    final matches = <(ArchivedChat, String)>[];
    final pattern = RegExp(RegExp.escape(query), caseSensitive: false);
    for (final chat in entries) {
      for (final turn in chat.turns) {
        final at = turn.indexOf(pattern);
        if (at < 0) continue;
        final start = at > 22 ? at - 22 : 0;
        final end = at + 110;
        matches.add((
          chat,
          (start > 0 ? '…' : '') +
              turn.substring(start, end < turn.length ? end : null),
        ));
        break;
      }
    }
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(pageInset),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: '搜索提问和回答',
              ),
              onChanged: (text) => setState(() => query = text.trim()),
              enableSuggestions: false,
              autocorrect: false,
              enableIMEPersonalizedLearning: false,
            ),
          ),
        ),
        if (matches.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                query.isEmpty ? '还没有已发送的对话' : '没有匹配的对话',
                style: TextStyle(color: muted(c)),
              ),
            ),
          ),
        SliverList.builder(
          itemCount: matches.length,
          itemBuilder: (c, i) {
            final (chat, sample) = matches[i];
            return ListTile(
              title: Text(
                chat.title ?? chat.turns.first.split('\n').first,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                query.isEmpty ? '共 ${chat.turns.length ~/ 2} 轮' : sample,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: busy ? null : () => Navigator.pop(c, chat.id),
              trailing: IconButton(
                tooltip: '删除对话',
                onPressed: busy ? null : () => remove(chat: chat),
                icon: const Icon(Icons.delete_outline),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget memory(BuildContext c) => ListView(
    padding: const EdgeInsets.all(pageInset),
    children: [
      Text(
        '仅保存你主动添加的内容。记忆跟随当前模型和账号，发送前可核对。',
        style: TextStyle(color: muted(c), height: 1.5),
      ),
      const SizedBox(height: 16),
      TextField(
        controller: editor,
        enabled: !busy,
        enableSuggestions: false,
        autocorrect: false,
        enableIMEPersonalizedLearning: false,
        maxLength: 120,
        decoration: const InputDecoration(
          labelText: '添加记忆',
          hintText: '例如，先讲思路，再列公式',
        ),
      ),
      Align(
        alignment: Alignment.centerRight,
        child: FilledButton.icon(
          onPressed: busy ? null : add,
          icon: const Icon(Icons.add),
          label: const Text('保存记忆'),
        ),
      ),
      const SizedBox(height: 20),
      Text('已保存 ${store.notes.length} / 12', style: rowTitle),
      for (final note in store.notes)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(note),
          trailing: IconButton(
            tooltip: '删除记忆',
            onPressed: busy ? null : () => remove(note: note),
            icon: const Icon(Icons.delete_outline),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(store.model, overflow: TextOverflow.ellipsis),
          bottom: const TabBar(
            tabs: [
              Tab(text: '历史对话'),
              Tab(text: '长期记忆'),
            ],
          ),
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (busy) const LinearProgressIndicator(),
              Expanded(
                child: TabBarView(
                  children: [history(context), memory(context)],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
