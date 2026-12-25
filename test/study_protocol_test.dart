import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['CAMPUS_RUNTIME'];
  test(
    'only a single declared complete call is accepted in planning',
    () async {
      final temp = await Directory.systemTemp.createTemp('study_fixture');
      addTearDown(() => temp.delete(recursive: true));
      final runner = File('${temp.path}/Run.kt');
      await runner.writeAsString(r'''
package org.campusos.campusos
import org.json.JSONArray
import org.json.JSONObject

fun main() {
    val args = mapOf("provider" to "openai","model" to "demo","mode" to "plan","question" to "计算")
    val request = ModelGrant.Request.parse(args)!!
    fun packet(fields: Map<String,String>) = StudyPacket.create(request,fields)
    val plan = packet(args)
    val body = JSONObject(plan.body)
    check(!body.getBoolean("store") && body.getJSONArray("tools").length() == 4)
    check(body.getJSONArray("messages").length() == 1)
    val follow = args + mapOf("mode" to "result","name" to "calculate","value" to "2+3","id" to "a","result" to "5")
    val result = packet(follow)
    val parsed = JSONObject(result.body)
    check(!parsed.has("tools"))
    val rows = parsed.getJSONArray("messages")
    check(rows.length() == 3 && rows.getJSONObject(2).getString("tool_call_id") == "a")
    check(rows.getJSONObject(2).getString("content").endsWith("\n5"))
    for (fields in listOf(args + ("body" to "{}"),args + ("model" to "other"),
        follow + ("result" to "cookie=example"),follow + ("result" to "x".repeat(8001)),
        follow + ("name" to "other"),follow - "id")) {
        check(runCatching { packet(fields) }.isFailure)
    }
    val grant = ModelGrant { 0L }
    val secret = "demo" + "pass"
    fun approved() = follow + ("key" to grant.approve(request, secret, result)!!)
    check(!grant.dispatch(approved() + ("result" to "6")) { _,_ -> error("edited") })
    check(!grant.dispatch(approved() + ("body" to "{}")) { _,_ -> error("replaced") })
    val once = approved()
    check(grant.dispatch(once) { verified, key ->
        check(key == secret && verified["body"] == result.body && verified["mode"] == "result")
    })
    check(!grant.dispatch(once) { _,_ -> error("replayed") })
    val proposal = StudyTools.call("req_1","calculate","(6+2)^2")
    val calls = JSONArray().put(proposal)
    val msg = JSONObject().put("role","assistant").put("tool_calls",calls)
    val choice = JSONObject().put("message",msg).put("finish_reason","tool_calls")
    val response = JSONObject().put("choices",JSONArray().put(choice))
    fun read(plan: Boolean = true) = StudyTools.response(response.toString(),"do-not-echo",plan)
    fun rejected() = check(runCatching { read() }.isFailure)
    check(StudyTools.schemas().length() == 4)
    check(read() == mapOf("id" to "req_1","name" to "calculate","value" to "(6+2)^2"))
    check(runCatching { read(false) }.isFailure)
    calls.put(proposal)
    rejected()
    calls.remove(1)
    val fn = proposal.getJSONObject("function")
    fn.put("name","unknown")
    rejected()
    fn.put("name","read_page")
    rejected()
    fn.put("name","search")
    for (arg in listOf("{","{}","{\"value\":1}","{\"value\":\"q\",\"extra\":1}")) {
        fn.put("arguments",arg)
        rejected()
    }
    for (arg in listOf("do-not-echo", "a".repeat(1025),"\u202edeceptive","q\nq")) {
        fn.put("arguments",JSONObject().put("value",arg).toString())
        rejected()
    }
    msg.remove("tool_calls")
    msg.put("content","64")
    choice.put("finish_reason","length")
    rejected()
    choice.put("finish_reason","stop")
    check(read(false) == mapOf("answer" to "64"))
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
        'android/app/src/main/kotlin/org/campusos/campusos/StudyTools.kt',
        'android/app/src/main/kotlin/org/campusos/campusos/StudyPacket.kt',
        'android/app/src/main/kotlin/org/campusos/campusos/ModelGrant.kt',
        'android/app/src/main/kotlin/org/campusos/campusos/ModelText.kt',
      ]);
      expect(compile.exitCode, 0, reason: 'Native fixture compilation failed');
      final run = await Process.run('java', [
        '-cp',
        out + (Platform.isWindows ? ';' : ':') + runtime,
        'org.campusos.campusos.RunKt',
      ]);
      expect(run.exitCode, 0, reason: 'Unexpected tool acceptance');
    },
    skip: compiler == null || runtime == null
        ? 'Set CAMPUS_COMPILER and CAMPUS_RUNTIME for Kotlin fixtures'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
