/// Public, platform-neutral values. Never include cookies, names or URLs.
enum Campus {
  chaoxing('学习通'),
  unipus('U 校园'),
  mooc('中国大学 MOOC');

  const Campus(this.label);
  final String label;
}

/// A point-in-time UI observation, never authorization to use a session.
enum SessionHint { unknown, signIn, observed, cleared, unavailable }

abstract interface class Portal {
  Future<SessionHint> open(Campus campus);
  Future<SessionHint> clear(Campus campus);
}

typedef StudyTask = ({
  String id, // App-local identifier, never a platform token or link.
  Campus campus,
  String title,
  String course,
  DateTime? due, // UTC if known. Null means no known deadline.
});

abstract interface class TaskSource {
  bool get demo;
  Future<List<StudyTask>> list();
}

enum Intent { deadlines, accounts, help }

abstract interface class Tutor {
  Stream<String> reply(String prompt, Intent intent, List<StudyTask> tasks);
}

enum EventKind { open, clear, list }

abstract interface class Monitor {
  void record(EventKind event, Duration elapsed, bool success);
}
