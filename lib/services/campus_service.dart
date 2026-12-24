import '../contracts/campus.dart';
import '../planning/plan.dart';

/// Only user-initiated requests call this service. Never expose it to Tutor.
final class AccountService {
  AccountService(this._portal, this._monitor);
  final Portal _portal;
  final Monitor _monitor;
  bool _busy = false;

  Future<SessionHint> open(Campus campus) => _perform(campus, false);
  Future<SessionHint> clear(Campus campus) => _perform(campus, true);

  Future<SessionHint> _perform(Campus campus, bool clear) async {
    if (_busy) return SessionHint.unavailable;
    _busy = true;
    final timer = Stopwatch()..start();
    var hint = SessionHint.unavailable;
    try {
      hint = await (clear ? _portal.clear(campus) : _portal.open(campus));
    } catch (_) {
      // Never forward raw browser exceptions or callback URLs.
    } finally {
      _busy = false;
      _observe(
        _monitor,
        clear ? EventKind.clear : EventKind.open,
        timer,
        hint != SessionHint.unavailable,
      );
    }
    return hint;
  }
}

final class StudyService {
  StudyService(this._source, this._tutor, this._monitor);
  final TaskSource _source;
  final Tutor _tutor;
  final Monitor _monitor;
  bool get demo => _source.demo;

  Future<List<StudyTask>> tasks() async {
    final timer = Stopwatch()..start();
    var ok = false;
    try {
      final result = ordered(await _source.list());
      ok = true;
      return result;
    } catch (_) {
      throw StateError('Task list unavailable');
    } finally {
      _observe(_monitor, EventKind.list, timer, ok);
    }
  }

  Stream<String> ask(String input, {StudyTask? attachment}) async* {
    if (!demo) throw UnsupportedError('Live tutoring disabled');
    final intent = attachment == null ? plan(input) : Intent.deadlines;
    var context = intent == Intent.deadlines ? await tasks() : <StudyTask>[];
    if (attachment != null) {
      context = context
          .where(
            (task) =>
                task.id == attachment.id && task.campus == attachment.campus,
          )
          .toList();
      if (context.isEmpty) throw StateError('Unknown task');
    }
    yield* _tutor.reply(input, intent, List.unmodifiable(context));
  }
}

void _observe(Monitor monitor, EventKind event, Stopwatch timer, bool ok) {
  try {
    monitor.record(event, timer.elapsed, ok);
  } catch (_) {
    // Optional diagnostics cannot alter execution.
  }
}
