import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'agent_run.dart';

typedef TaskStore = Future<Map<Object?, Object?>?> Function(
  String? revision,
  List<int>? data,
);

/// A row contains no callable operation. Rendering a queue cannot start a run.
final class QueuedTask {
  QueuedTask._(this.id, this.chat, this.effort, this._data, AgentRun restored)
    : goal = restored.goal,
      tools = restored.tools,
      nativeTools = restored.nativeTools,
      results = restored.results,
      revisions = restored.revisions;

  final String id, chat, goal, _data;
  final String? effort;
  final bool nativeTools;
  final Map<String, String> tools;
  final List<Observation> results;
  final List<String> revisions;
  Object? _owner;

  Map<String, String> _encode() => {
    'id': id,
    'chat': chat,
    'effort': effort ?? 'default',
    'run': _data,
  };
}

/// One binding per task. Save captures a settled snapshot immediately, even
/// if the app disposes its views while earlier writes are still in progress.
final class TaskBinding {
  TaskBinding._(
    this._queue,
    this.id,
    this.chat,
    this.effort,
    this.run,
    this._saved,
  ) : _born = _queue._pending.putIfAbsent(chat, Object.new) {
    _saved?._owner = _owner;
  }

  final TaskQueue _queue;
  final String id, chat;
  final String? effort;
  final AgentRun run;
  final _owner = Object();
  final Object _born;
  QueuedTask? _saved;
  bool _ended = false;

  bool get _live =>
      !_ended &&
      (_saved == null
          ? identical(_born, _queue._pending[chat])
          : _saved!._owner == _owner && _queue._rows.contains(_saved));

  Future<void> save() async {
    if (!_live) throw StateError('Inactive task');
    final snapshot = _queue._inspect(id, chat, effort, run.checkpoint());
    snapshot._owner = _owner;
    await _queue._serial(() async {
      await _queue._ensureLoaded();
      if (!_live) throw StateError('Stale task');
      final previous = _saved;
      final next = [..._queue._rows];
      if (previous == null) {
        if (next.any((row) => row.id == id)) throw StateError('Duplicate task');
        next.add(snapshot);
      } else {
        if (previous._data == snapshot._data) return;
        next[next.indexOf(previous)] = snapshot;
      }
      await _queue._write(next);
      _saved = snapshot;
    });
  }

  /// Completion and explicit stop delete the durable row. Disposing a
  /// screen does not imply deletion.
  Future<void> discard() => _queue._serial(() async {
    if (!_live) return;
    final saved = _saved;
    if (saved != null) await _queue._remove(saved);
    _ended = true;
  });
}

/// Own one queue per provider/model/account. The platform binds that scope
/// cryptographically. The thread id is checked again when opening a row.
final class TaskQueue {
  TaskQueue(this._store, Map<String, String> catalogue)
    : _catalogue = Map.unmodifiable(catalogue);
  final TaskStore _store;
  final Map<String, String> _catalogue;
  static const _limit = 1024 * 1024;
  static const _efforts = {
    null,
    'none',
    'low',
    'medium',
    'high',
    'xhigh',
    'max',
  };
  final _random = Random.secure();
  Future<void>? _tail;
  String? _revision;
  bool _readAttempted = false;
  // Unsaved bindings share an identity only within their own conversation.
  final _pending = <String, Object>{};
  List<QueuedTask> _rows = const [];

  Future<T> _serial<T>(Future<T> Function() f) {
    final last = _tail;
    final result = last == null ? Future<T>.sync(f) : last.then((_) => f());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  QueuedTask _inspect(String id, String chat, String? effort, String data) {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id) ||
        !RegExp(r'^chat-[0-9]{1,20}-[0-9]{1,10}$').hasMatch(chat) ||
        !_efforts.contains(effort)) {
      throw const FormatException();
    }
    final run = AgentRun.restore(data, _catalogue, () => false);
    if (run.nativeTools && effort != 'none') throw const FormatException();
    return QueuedTask._(id, chat, effort, data, run);
  }

  Future<List<QueuedTask>> load() => _serial(_read);

  Future<void> _ensureLoaded() async {
    if (_revision == null) await _read();
  }

  Future<List<QueuedTask>> _read() async {
    _readAttempted = true;
    final previous = _revision;
    _revision = null;
    try {
      final reply = await _store(null, null);
      final version = reply!['revision'] as String;
      final bytes = reply['data'] as List<int>?;
      if (version.isEmpty != (bytes == null)) throw const FormatException();
      if (version != previous) {
        // Another engine may have cleared the queue. Pending bindings
        // created against the old revision must not adopt the new one.
        if (previous != null) _pending.clear();
        final rows = <QueuedTask>[];
        if (bytes != null) {
          if (bytes.length > _limit) throw const FormatException();
          final root = jsonDecode(utf8.decode(bytes)) as Map;
          final list = root['tasks'] as List;
          if (root['v'] != 1 || root.length != 2 || list.length > 32) {
            throw const FormatException();
          }
          final ids = <String>{};
          for (final row in list.cast<Map>()) {
            final id = row['id'] as String;
            final level = row['effort'] as String;
            if (row.length != 4 || !ids.add(id)) throw const FormatException();
            rows.add(
              _inspect(
                id,
                row['chat'] as String,
                level == 'default' ? null : level,
                row['run'] as String,
              ),
            );
          }
        }
        _rows = List.unmodifiable(rows);
      }
      _revision = version;
      return _rows;
    } catch (_) {
      _rows = const [];
      _pending.clear();
      throw const FormatException();
    }
  }

  Future<void> _write(List<QueuedTask> rows) async {
    final version = _revision;
    if (version == null) throw StateError('Reload queue');
    final bytes = utf8.encode(
      jsonEncode({
        'v': 1,
        'tasks': [for (final row in rows) row._encode()],
      }),
    );
    if (rows.length > 32 || bytes.length > _limit) {
      throw StateError('Queue full');
    }
    _revision = null;
    try {
      final saved = await _store(version, bytes);
      final next = saved?['revision'];
      if (next is! String || next.isEmpty || next == version) {
        throw const FormatException();
      }
      _rows = List.unmodifiable(rows);
      _revision = next;
    } catch (_) {
      _rows = const [];
      _pending.clear();
      throw StateError('Reload queue');
    }
  }

  TaskBinding track(String chat, String? effort, AgentRun run) {
    // Pin the first revision now, before another engine can clear the queue.
    if (_revision == null) unawaited(_serial(_read));
    final id = List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return TaskBinding._(this, id, chat, effort, run, null);
  }

  /// Paused progress has no time limit and conveys no authorization.
  /// A sheet may stay open while another engine deletes a chat. Recheck
  /// the revision, original thread, effort, protocol and owner before use.
  Future<TaskBinding> resume(
    QueuedTask item, {
    required String chat,
    required String? effort,
    required bool nativeTools,
    required bool Function() current,
  }) => _serial(() async {
    if (!current() ||
        item.chat != chat ||
        item.effort != effort ||
        item.nativeTools != nativeTools ||
        !_rows.contains(item)) {
      throw StateError('Mismatched task');
    }
    await _read();
    if (!_rows.contains(item) || !current()) throw StateError('Stale task');
    late final TaskBinding binding;
    final run = AgentRun.restore(
      item._data,
      _catalogue,
      () => binding._live && current(),
    );
    binding = TaskBinding._(this, item.id, chat, effort, run, item);
    return binding;
  });

  Future<void> _remove(QueuedTask item) async {
    if (!_rows.contains(item)) throw StateError('Stale task');
    await _write([..._rows]..remove(item));
  }

  Future<void> remove(QueuedTask item) => _serial(() => _remove(item));

  Future<void> clear({String? chat}) => _serial(() async {
    // Only a fresh queue may load implicitly. After a failed read or a
    // revision conflict the caller must inspect the queue again before clearing.
    if (!_readAttempted) await _read();
    await _write([
      if (chat != null)
        for (final row in _rows)
          if (row.chat != chat) row,
    ]);
    if (chat == null) {
      _pending.clear();
    } else {
      _pending.remove(chat);
    }
  });
}
