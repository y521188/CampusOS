import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['CAMPUS_RUNTIME'];
  test(
    'offers are scoped to a single application, screen and task',
    () async {
      final dir = await Directory.systemTemp.createTemp('phone_fixture');
      addTearDown(() => dir.delete(recursive: true));
      final runner = File('${dir.path}/Run.kt');
      await runner.writeAsString(r'''
package org.campusos.campusos
fun main() {
    var time = 0L
    val request = ModelGrant.Request.parse(mapOf("provider" to "qwen","model" to "demo",
        "question" to "查找 英语 和 123456"))!!
    fun fresh() = PhoneTask(request, mapOf("app.a" to "课程","app.b" to "笔记")) { time }
    fun opened(): PhoneTask {
        val task = fresh()
        val first = task.offer(null, emptyList())!!
        check(task.take(first, "OPEN 0") == PhoneTask.Choice.Open("app.a"))
        check(task.take(first, "OPEN 0") == null)
        return task
    }
    val labels = listOf("课程", "填入文字")
    val run = opened()
    check(run.take(run.offer("app.a", labels)!!, "TAP 0") == PhoneTask.Choice.Control(0,null))
    check(run.take(run.offer("app.a", labels)!!, "TYPE 1 英语") == PhoneTask.Choice.Control(1,"英语"))
    check(run.take(run.offer("app.a", labels)!!, "BACK") == PhoneTask.Choice.Back)
    check(run.take(run.offer("app.a", labels)!!, "OPEN 1") == PhoneTask.Choice.Open("app.b"))
    check(run.offer("app.a", labels) == null)
    for (bad in listOf("TAP 3","OPEN 9","OPEN 0","TAP 0\nTAP 0","TYPE 1 123456",
        "TYPE 1 任意内容","TYPE 0 英语","TAP 1", "BACK", "shell", "OPEN 1 x")) {
        val t = opened()
        check(t.take(t.offer("app.a", labels)!!,bad) == null)
        check(!t.live)
    }
    val stopped = opened()
    val turn = stopped.offer("app.a", labels)!!
    stopped.stop()
    check(stopped.take(turn,"TAP 0")==null)
    val limit = opened()
    repeat(11) { check(limit.take(limit.offer("app.a", labels)!!,"TAP 0") != null) }
    check(limit.offer("app.a",labels)==null)
    val expired = opened()
    time = 180000
    check(expired.offer("app.a",labels)==null)
}
''');
      final out = '${dir.path}/bin';
      final build = await Process.run('java', [
        '-cp',
        compiler!,
        'org.jetbrains.kotlin.cli.jvm.K2JVMCompiler',
        '-no-stdlib',
        '-no-reflect',
        '-classpath',
        runtime!,
        '-d',
        out,
        runner.path,
        'android/app/src/main/kotlin/org/campusos/campusos/ModelGrant.kt',
        'android/app/src/main/kotlin/org/campusos/campusos/PhoneTask.kt',
      ]);
      expect(build.exitCode, 0, reason: build.stderr.toString());
      final run = await Process.run('java', [
        '-cp',
        out + (Platform.isWindows ? ';' : ':') + runtime,
        'org.campusos.campusos.RunKt',
      ]);
      expect(run.exitCode, 0, reason: run.stderr.toString());
    },
    skip: compiler == null || runtime == null
        ? 'Kotlin toolchain required'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
