import '../contracts/campus.dart';

Intent plan(String input) {
  if (RegExp('登录|退出|连接|账号').hasMatch(input)) return Intent.accounts;
  if (RegExp('截止|待办|任务|作业').hasMatch(input)) return Intent.deadlines;
  return Intent.help;
}

List<StudyTask> ordered(Iterable<StudyTask> rows) {
  final ids = <(Campus, String)>{};
  final result = rows.toList();
  for (final row in result) {
    if (row.id.trim().isEmpty ||
        !ids.add((row.campus, row.id)) ||
        row.due?.isUtc == false) {
      throw const FormatException('Invalid task identity or time');
    }
  }
  result.sort((a, b) {
    final time = a.due == null
        ? (b.due == null ? 0 : 1)
        : (b.due == null ? -1 : a.due!.compareTo(b.due!));
    if (time != 0) return time;
    final platform = a.campus.name.compareTo(b.campus.name);
    return platform != 0 ? platform : a.id.compareTo(b.id);
  });
  return List.unmodifiable(result);
}
