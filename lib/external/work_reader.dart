import 'dart:convert';

import '../contracts/campus.dart';
import 'android_host.dart';
import 'portal.dart';

enum PageState { login, unknown, partial, page, unavailable }

/// Scope is one visible page, never all enrolled courses.
typedef WorkPage = ({PageState state, List<StudyTask> tasks});

final class WorkReader {
  static const _entry = {
    Campus.chaoxing: 'https://mooc1.chaoxing.com/mooc-ans/work/stu-work?ut=s',
    Campus.unipus: 'https://u.unipus.cn/index',
    Campus.mooc: 'https://www.icourse163.org/',
  };
  int _sequence = 0;
  bool _busy = false;
  String? _entryFor(Campus campus, bool uai) {
    if (uai && campus != Campus.unipus) return null;
    final entry = uai ? 'https://uai.unipus.cn/' : _entry[campus]!;
    return PlatformPortal.allows(campus, Uri.parse(entry)) ? entry : null;
  }

  /// Reopen the same platform edition for manual navigation. No page data,
  /// task identifier or user-supplied link can select the destination.
  Future<bool> visit(Campus campus, {bool uai = false}) async {
    final entry = _entryFor(campus, uai);
    if (_busy || entry == null) return false;
    _busy = true;
    try {
      final hint = await AndroidHost().visit(
        campus,
        Uri.parse(entry),
        (url) => PlatformPortal.allows(campus, url),
      );
      // Only indicates that the browser returned, never an authenticated user.
      return hint != SessionHint.unavailable && hint != SessionHint.cleared;
    } catch (_) {
      return false;
    } finally {
      _busy = false;
    }
  }

  Future<WorkPage> read(Campus campus, {bool uai = false}) async {
    const failed = (state: PageState.unavailable, tasks: <StudyTask>[]);
    final entry = _entryFor(campus, uai);
    if (_busy || entry == null) return failed;
    _busy = true;
    try {
      final result = await AndroidHost.readPage(
        campus,
        entry,
        PlatformPortal.domains(campus),
      );
      if (result == null || result.length > 49152) return failed;
      final raw = jsonDecode(result) as Map;
      if (raw.length != 2) return failed;
      final state = PageState.values.byName(raw['state']);
      final items = raw['items'] as List;
      if (items.length > 60 ||
          items.isEmpty !=
              (state != PageState.page && state != PageState.partial)) {
        return failed;
      }
      final rows = <StudyTask>[];
      final batch = ++_sequence;
      for (final item in items) {
        if (item is! Map || item.length != 3 || !item.containsKey('due')) {
          return failed;
        }
        final title = _label(item['title']);
        final course = _label(item['course']);
        if (title.isEmpty) return failed;
        rows.add((
          id: 'page-$batch-${rows.length}',
          campus: campus,
          title: title,
          course: course,
          due: _deadline(item['due']),
        ));
      }
      return (state: state, tasks: List<StudyTask>.unmodifiable(rows));
    } catch (_) {
      return failed;
    } finally {
      _busy = false;
    }
  }

  String _label(String value) {
    if (value.length > 120 ||
        RegExp(
          r'https?:|@|cookie|token|bearer|密码|学号|姓名|账号|身份证|答案[:：]|密钥|sk-|[0-9]{8}|\p{Cf}|[\x00-\x1f]',
          unicode: true,
          caseSensitive: false,
        ).hasMatch(value)) {
      throw const FormatException();
    }
    return value.trim();
  }

  // Only full platform timestamps in China Standard Time. Do not infer a year.
  DateTime? _deadline(Object? value) {
    if (value is! List || value.length != 6 || !value.every((n) => n is int)) {
      return null;
    }
    final t = DateTime.utc(
      value[0],
      value[1],
      value[2],
      value[3],
      value[4],
      value[5],
    );
    if (t.year < 2000 ||
        t.year > 2100 ||
        t.year != value[0] ||
        t.month != value[1] ||
        t.day != value[2] ||
        t.hour != value[3] ||
        t.minute != value[4] ||
        t.second != value[5]) {
      return null;
    }
    return t.subtract(const Duration(hours: 8));
  }
}
