import 'dart:async';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/contracts/campus.dart';
import 'package:campusos/external/demo_tutor.dart';
import 'package:campusos/external/portal.dart';
import 'package:campusos/planning/plan.dart';
import 'package:campusos/services/campus_service.dart';
import 'package:flutter_test/flutter_test.dart';

class Host implements SessionHost {
  final active = Campus.values.toSet();
  final ready = Completer<SessionHint>();
  @override
  Future<bool> eraseOnly(Campus platform) async => active.remove(platform);
  @override
  Future<SessionHint> visit(
    Campus platform,
    Uri entry,
    bool Function(Uri) allow,
  ) {
    expect(allow(entry), isTrue);
    return ready.future;
  }
}

class Fault implements Monitor {
  @override
  void record(EventKind event, Duration elapsed, bool success) =>
      throw StateError('diagnostics');
}

class Live implements TaskSource {
  @override
  bool get demo => false;
  @override
  Future<List<StudyTask>> list() => throw StateError('sensitive');
}

void main() {
  test('demo tasks and incremental tutor stay local', () async {
    final service = demoStudy(clock: () => DateTime.utc(2026));
    expect(service.demo, isTrue);
    final rows = await service.tasks();
    expect(rows.map((e) => e.id), ['scope', 'read', 'lab']);
    expect(rows.first.due, DateTime.utc(2026, 1, 1, 2));
    expect(await service.ask('截止').toList(), ['[演示] ', '范围管理']);
    expect(await service.ask('退出登录').join(), '[演示] 请从平台管理连接账号');
    expect(await service.ask('private').join(), isNot(contains('private')));
    expect(await service.ask('任务').first, '[演示] ');
  });
  test('task identity is scoped and dates must be UTC', () {
    StudyTask row(Campus campus, [DateTime? due]) =>
        (campus: campus, id: 'a', title: 'a', course: 'b', due: due);
    final a = row(Campus.mooc);
    expect(() => ordered([a, a]), throwsFormatException);
    expect(ordered([a, row(Campus.unipus)]), hasLength(2));
    expect(
      () => ordered([row(Campus.mooc, DateTime(2026))]),
      throwsFormatException,
    );
  });
  test('refuse live tutoring and mask task failures', () async {
    final service = StudyService(Live(), DemoTutor(), Fault());
    await expectLater(service.ask('作业').join(), throwsUnsupportedError);
    await expectLater(
      service.tasks(),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'Task list unavailable',
        ),
      ),
    );
  });
  test('entry is scoped to a platform and validated on redirects', () async {
    for (final campus in Campus.values) {
      final host = Host()..ready.complete(SessionHint.cleared);
      expect(await accounts(host).open(campus), SessionHint.unknown);
    }
    for (final url in [
      'http://www.icourse163.org',
      'https://www.icourse163.org.evil.test',
      'https://x@www.icourse163.org',
      'https://www.icourse163.org:444',
      'https://u.unipus.cn',
      'file:///secret',
    ]) {
      expect(PlatformPortal.allows(Campus.mooc, Uri.parse(url)), isFalse);
    }
  });
  test('serialize, mask exceptions and clear only selected platform', () async {
    final host = Host();
    final service = AccountService(PlatformPortal(host), Fault());
    final pending = service.open(Campus.mooc);
    expect(await service.clear(Campus.mooc), SessionHint.unavailable);
    host.ready.completeError(StateError('sensitive'));
    expect(await pending, SessionHint.unavailable);
    expect(await service.clear(Campus.mooc), SessionHint.cleared);
    expect(host.active, {Campus.chaoxing, Campus.unipus});
    expect(await service.clear(Campus.mooc), SessionHint.unavailable);
  });
  test('an observed session does not enable live tutoring', () async {
    final host = Host()..ready.complete(SessionHint.observed);
    expect(await accounts(host).open(Campus.unipus), SessionHint.observed);
    await expectLater(
      StudyService(Live(), DemoTutor(), Fault()).ask('任务').join(),
      throwsUnsupportedError,
    );
  });
}
