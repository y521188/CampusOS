import '../contracts/campus.dart';

final class Counters implements Monitor {
  final _counts = <(EventKind, bool), int>{};
  int count(EventKind event, bool success) => _counts[(event, success)] ?? 0;
  @override
  void record(EventKind event, Duration elapsed, bool success) {
    _counts[(event, success)] = count(event, success) + 1;
  }
}
