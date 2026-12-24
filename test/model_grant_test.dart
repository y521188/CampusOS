import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['CAMPUS_RUNTIME'];
  test(
    'native receipts expire, are single-use and bind the exact request',
    () async {
      final temp = await Directory.systemTemp.createTemp('model_grant');
      addTearDown(() => temp.delete(recursive: true));
      final runner = File('${temp.path}/Run.kt');
      await runner.writeAsString(r'''
package org.campusos.campusos
fun main() {
 var time = 0L
 val gate = ModelGrant { time }
 val args = mapOf("provider" to "deepseek","model" to "demo","question" to "问\n答")
 val request = ModelGrant.Request.parse(args)!!
 val example = "fixture" + 123
 val body = """{"model":"demo","messages":[{"role":"user","content":"问\n答"}]}"""
 check(request.body == body)
 fun ticket(): Map<String,String> {
    val id = gate.approve(request, example)!!
    check(id != example)
    return mapOf("model" to "demo","provider" to "deepseek","key" to id,"body" to body)
 }
 fun consume(args: Map<String,String>): String? {
   var sent: String? = null
   val ok = gate.dispatch(args + ("hidden" to "drop")) { request, value ->
     check(request.keys == setOf("provider","model","account","body"))
     check(request["body"] == body && request["model"] == "demo")
     check(request["provider"] == "deepseek" && request["account"] == null)
     sent=value
   }
   check(ok == (sent != null))
   return sent
 }
 val first = ticket()
 check(consume(first) == example)
 check(consume(first) == null)
 for (field in listOf("account","provider","model","key","body")) {
    val original = ticket()
    check(consume(original + (field to "changed")) == null)
    check(consume(original) == null)
 }
 val late = ticket()
 time += 5000
 check(consume(late) == null)
 val stopped = ticket()
 gate.revoke()
 check(consume(stopped) == null)
 for (change in listOf("provider" to "unknown","provider" to "cloudflare","model" to "bad\nid",
                        "question" to "\u202eabc","account" to "unexpected")) {
    check(ModelGrant.Request.parse(args + change) == null)
 }
 check(gate.approve(request, "short") == null)
}
''');
      final out = '${temp.path}/out';
      final compile = await Process.run('java', [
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
      ]);
      expect(compile.exitCode, 0, reason: 'Native fixture compilation failed');
      final run = await Process.run('java', [
        '-cp',
        out + (Platform.isWindows ? ';' : ':') + runtime,
        'org.campusos.campusos.RunKt',
      ]);
      expect(run.exitCode, 0, reason: 'Unexpected native authorization result');
    },
    skip: compiler == null || runtime == null
        ? 'Set CAMPUS_COMPILER and CAMPUS_RUNTIME for Kotlin fixtures'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
