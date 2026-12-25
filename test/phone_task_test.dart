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
        "question" to "查找 英语 和 课程"))!!
    val unsafe = ModelGrant.Request.parse(mapOf("provider" to "qwen","model" to "demo",
        "question" to "输入验证码 １２３４"))!!
    check(runCatching { PhoneTask(unsafe, mapOf("a.b" to "课程")) { time } }.isFailure)
    fun PhoneTask.issue(app: String?, labels: List<String>): PhoneTask.Turn {
        val t = offer(app,labels)!!
        check(take(t,"DONE")==null)
        check(dispatch(t) && !dispatch(t))
        return t
    }
    fun fresh() = PhoneTask(request, mapOf("app.a" to "课程","app.b" to "笔记")) { time }
    fun opened(): PhoneTask {
        val task = fresh()
        val first = task.issue(null, emptyList())
        check(task.take(first, "OPEN 0") == PhoneTask.Choice.Open("app.a"))
        check(task.take(first, "OPEN 0") == null)
        return task
    }
    val labels = listOf("课程", "填入文字")
    for (unsafeLabel in listOf("支付","提交","提交作业","发送","Confirm","Delete","私人内容","登录")) {
        val unsafeTask = opened()
        check(unsafeTask.offer("app.a", listOf(unsafeLabel)) == null && !unsafeTask.live)
    }
    val cx = "com.chaoxing.mobile"
    val navigation = PhoneTask(request, mapOf(cx to "学习通", "app.b" to "笔记")) { time }
    check(navigation.take(navigation.issue(null, emptyList()), "OPEN 0") == PhoneTask.Choice.Open(cx))
    val page = listOf("填入文字", "我的课程")
    val turnCx = navigation.issue(cx, page)
    check("填入文字" !in turnCx.model.question && "控件 1 我的课程" in turnCx.model.question)
    check(navigation.take(turnCx, "TAP 1") == PhoneTask.Choice.Control(1, null))
    check(navigation.take(navigation.issue(cx, page), "TYPE 0 英语") == null && !navigation.live)
    check(!navigation.confirmText(PhoneTask.Choice.Control(0, "英语")))
    val run = opened()
    check(run.take(run.issue("app.a", labels), "TAP 0") == PhoneTask.Choice.Control(0,null))
    val write = run.take(run.issue("app.a", labels), "TYPE 1 英语") as PhoneTask.Choice.Control
    check(write == PhoneTask.Choice.Control(1,"英语") && run.confirmText(write))
    check(run.take(run.issue("app.a", labels), "BACK") == PhoneTask.Choice.Back)
    check(run.take(run.issue("app.a", labels), "OPEN 1") == PhoneTask.Choice.Open("app.b"))
    val wrong = opened()
    val proposal = wrong.take(wrong.issue("app.a", labels), "TYPE 1 英语") as PhoneTask.Choice.Control
    check(!wrong.confirmText(proposal.copy()) && !wrong.live)
    check(run.offer("app.a", labels) == null)
    for (bad in listOf("TAP 3","OPEN 9","OPEN 0","TAP 0\nTAP 0","TYPE 1 123456",
        "TYPE 1 任意内容","TYPE 0 英语","TAP 1", "BACK", "shell", "OPEN 1 x")) {
        val t = opened()
        check(t.take(t.issue("app.a", labels),bad) == null)
        check(!t.live)
    }
    val stopped = opened()
    val turn = stopped.issue("app.a", labels)
    stopped.stop()
    check(stopped.take(turn,"TAP 0")==null)
    val limit = opened()
    repeat(11) { check(limit.take(limit.issue("app.a", labels),"TAP 0") != null) }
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
