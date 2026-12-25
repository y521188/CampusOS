import '../contracts/campus.dart';
import 'campus_service.dart';

class Thread {
  String draft = '';
  StudyTask? attachment;
  final messages = <({bool user, String body})>[];
  bool busy = false;
  String get title =>
      messages.isEmpty ? '新对话' : messages.first.body.split('\n').first;
}

typedef WorkSnapshot = ({String state, List<StudyTask> tasks});
typedef WorkActions = ({
  Future<WorkSnapshot> Function(Campus, bool) read,
  Future<bool> Function(Campus, bool) visit,
});

/// Live page data is returned only to its caller. It never becomes demo data
/// or context for Tutor, even when the platform reports a login hint.
final class Workspace {
  Workspace(this._accounts, this._demo, [this._work]);
  final WorkActions? _work;
  bool _browserBusy = false;
  Object? _enteringDemo;
  int _revision = 0;
  bool get supportsWork => _work != null;
  final AccountService _accounts;
  final StudyService _demo;
  final hints = <Campus, SessionHint>{};
  final _history = <Thread>[];
  List<Thread> get history => preview ? List.unmodifiable(_history) : const [];
  Thread? _paused;
  Thread current = Thread();
  List<StudyTask>? _samples;
  bool get preview => _samples != null;
  List<StudyTask> get tasks => _samples ?? const [];

  Future<void> connect(Campus campus) async {
    if (_browserBusy || _enteringDemo != null) return;
    final revision = _revision;
    _browserBusy = true;
    try {
      final hint = await _accounts.open(campus);
      if (_revision == revision) hints[campus] = hint;
    } finally {
      _browserBusy = false;
    }
  }

  /// Discard an in-flight response. The user still controls the visible
  /// browser, so keep the browser lock until the native call returns.
  void cancelWork() => _revision++;

  Future<T> _runWork<T>(
    Campus campus,
    bool ai,
    T failed,
    Future<T> Function(WorkActions) operation,
  ) async {
    final work = _work;
    if (work == null ||
        _browserBusy ||
        preview ||
        _enteringDemo != null ||
        (ai && campus != Campus.unipus)) {
      return failed;
    }
    final revision = _revision;
    _browserBusy = true;
    try {
      final result = await operation(work);
      return revision == _revision ? result : failed;
    } catch (_) {
      return failed;
    } finally {
      _browserBusy = false;
    }
  }

  Future<WorkSnapshot> readWork(Campus campus, bool ai) {
    const failed = (state: 'unavailable', tasks: <StudyTask>[]);
    return _runWork<WorkSnapshot>(campus, ai, failed, (work) async {
      final page = await work.read(campus, ai);
      switch (page.state) {
        case 'page':
        case 'partial':
          if (page.tasks.isEmpty || page.tasks.any((t) => t.campus != campus)) {
            return failed;
          }
          return (
            state: page.state,
            tasks: List<StudyTask>.unmodifiable(page.tasks),
          );
        case 'unknown':
        case 'login':
          return (state: page.state, tasks: const <StudyTask>[]);
        default:
          return failed;
      }
    });
  }

  Future<bool> visitWork(Campus campus, bool ai) {
    return _runWork(campus, ai, false, (work) => work.visit(campus, ai));
  }

  Future<void> startDemo() async {
    if (!_demo.demo) throw StateError('Demo only');
    if (preview || _enteringDemo != null) return;
    cancelWork();
    final entry = Object();
    _enteringDemo = entry;
    try {
      final samples = await _demo.tasks();
      if (!identical(_enteringDemo, entry)) return;
      _samples = samples;
      current = _paused ?? current;
      _paused = null;
    } finally {
      if (identical(_enteringDemo, entry)) _enteringDemo = null;
    }
  }

  void leaveDemo() {
    _enteringDemo = null;
    if (!preview) return;
    cancelWork();
    _samples = null;
    _paused = current;
    current = Thread();
  }

  void newChat() {
    if (current.messages.isNotEmpty ||
        current.draft.isNotEmpty ||
        current.attachment != null) {
      if (!_history.contains(current)) _history.insert(0, current);
      current = Thread();
    }
  }

  List<({int day, String time, String name})> get week => !preview
      ? const []
      : const [
          (day: 1, time: '08:00', name: '大学英语'),
          (day: 2, time: '10:00', name: '项目管理'),
          (day: 3, time: '14:00', name: '图像处理'),
          (day: 4, time: '08:00', name: '项目管理'),
          (day: 5, time: '10:00', name: '大学英语'),
        ];

  Future<void> send(String text) async {
    final thread = current;
    final task = thread.attachment;
    final prompt = text.trim();
    if (!preview || thread.busy || prompt.isEmpty) return;
    thread.busy = true;
    thread.attachment = null;
    thread.draft = '';
    _history.remove(thread);
    _history.insert(0, thread);
    thread.messages.add((
      user: true,
      body: task == null ? prompt : '${task.title}\n$prompt',
    ));
    try {
      final response = await _demo.ask(prompt, attachment: task).join();
      thread.messages.add((user: false, body: response));
    } catch (_) {
      thread.messages.add((user: false, body: '示例暂时不可用，请重试。'));
    } finally {
      thread.busy = false;
    }
  }
}
