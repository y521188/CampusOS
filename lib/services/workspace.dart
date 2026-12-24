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

/// In-memory demo. A browser observation never promotes demo data to live data.
final class Workspace {
  Workspace(this._accounts, this._demo);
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
    hints[campus] = await _accounts.open(campus);
  }

  Future<void> startDemo() async {
    if (!_demo.demo) throw StateError('Demo only');
    _samples = await _demo.tasks();
    current = _paused ?? current;
    _paused = null;
  }

  void leaveDemo() {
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
