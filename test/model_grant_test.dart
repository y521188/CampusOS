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
import java.io.InputStream
fun main() {
 streamFixture()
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
 val key = "example-only"
 fun text(provider:String,raw:String) = modelText(provider,raw,key)
 val ok = """{"choices":[{"finish_reason":"stop","message":{"role":"assistant","content":"ok"}}]}"""
 check(text("deepseek",ok)=="ok")
 for (bad in listOf(ok.replace("stop","length"), ok.replace("assistant","user"),
       ok.replace("ok",""),ok.replace("ok",key),ok.replace("ok","example\\u002donly"),
       """{"error":{}}""")) check(runCatching { text("deepseek",bad) }.isFailure)
 val split = """{"role":"assistant","stop_reason":"end_turn","content":[{"type":"thinking","text":"hidden"},{"type":"text","text":"example-"},{"type":"text","text":"only"}]}"""
 check(runCatching { text("anthropic",split) }.isFailure)
 check(text("anthropic",split.replace("only","ok"))=="example-ok")
 check(text("gemini","""{"candidates":[{"finishReason":"STOP","content":{"role":"model","parts":[{"thought":true,"text":"hidden"},{"text":"ok"}]}}]}""")=="ok")
 check(text("openai","""{"status":"completed","output":[{"type":"message","status":"completed","role":"assistant","content":[{"type":"output_text","text":"ok"}]}]}""")=="ok")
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
 for ((provider, models, levels) in listOf(
    Triple("deepseek",listOf("deepseek-flash","deepseek-v4-flash","deepseek-v4-pro"),
        listOf("none","low","high","max")),
    Triple("openai",listOf("gpt-5.4","gpt-5.4-2026-03-05"),
        listOf("none","low","medium","high","xhigh"))
 )) for (model in models) for (level in levels) {
    val params = args + mapOf("provider" to provider, "model" to model,"effort" to level)
    val parsed = ModelGrant.Request.parse(params, allowEffort = true)!!
    check(ModelGrant.Request.parse(params) == null)
    check(ModelGrant.Request.parse(params + ("mode" to "plan"),true) == null)
    for (bad in listOf(null,false,"",level.uppercase(),"auto","$level\n",
                       if (provider=="openai") "max" else "medium")) {
       check(ModelGrant.Request.parse(params + ("effort" to bad),true) == null)
    }
    for (change in listOf("provider" to "openRouter","model" to "$model-test")) {
       check(ModelGrant.Request.parse(params + change,true) == null)
    }
    val expected = if (provider=="openai")
        """{"model":"$model","input":"问\n答","store":false,"reasoning":{"effort":"$level"}}"""
    else {
        val suffix = if(level=="none") "\"thinking\":{\"type\":\"disabled\"}"
            else "\"reasoning_effort\":\"$level\""
        """{"model":"$model","messages":[{"role":"user","content":"问\n答"}],$suffix}"""
    }
    check(parsed.body == expected)
    fun issue() = params + mapOf("key" to gate.approve(parsed,example)!!,"body" to expected)
    val okGrant = issue()
    check(gate.dispatch(okGrant){ verified, _ -> check(verified["body"]==expected) })
    check(!gate.dispatch(okGrant){ _,_ -> error("replay") })
    for (change in listOf("effort" to "other","body" to body,"mode" to "plan")) {
       val fresh = issue()
       check(!gate.dispatch(fresh+change){ _,_ -> error("changed") })
       check(!gate.dispatch(fresh){ _,_ -> error("reuse") })
    }
    check(!gate.dispatch(issue()-"effort"){ _,_ -> error("omitted") })
 }
 check(!gate.dispatch(ticket()+("effort" to "high")){ _,_ -> error("injected") })
 val stream = args + mapOf("model" to "deepseek-flash", "stream" to true)
 check(ModelGrant.Request.parse(stream) == null)
 for (bad in listOf("stream" to false,"stream" to "true","stream" to null,"mode" to "plan",
      "provider" to "openai","model" to "other")) check(ModelGrant.Request.parse(stream+bad,true)==null)
 for (level in listOf(null,"none","high")) {
    val params = if (level == null) stream else stream+("effort" to level)
    val req = ModelGrant.Request.parse(params,true)!!
    val plain = ModelGrant.Request.parse(params-"stream",true)!!
    check(req.body==plain.body.dropLast(1)+""","stream":true}""")
    fun issue() = params + mapOf("key" to gate.approve(req,example)!!, "body" to req.body)
    check(gate.dispatch(issue()){ verified,_ -> check(verified["stream"]==true && verified["body"]==req.body) })
    val stopped = issue()
    gate.stop(stopped["key"])
    check(!gate.dispatch(stopped){ _,_ -> error("stopped") })
    check(!gate.dispatch(issue()-"stream"){ _,_ -> error("omitted") })
    check(!gate.dispatch(issue()+("stream" to false)){ _,_ -> error("changed") })
    check(!gate.dispatch(issue()+("body" to plain.body)){ _,_ -> error("body") })
    check(!gate.dispatch(issue()+mapOf("key" to gate.approve(plain,example)!!,"body" to plain.body)){ _,_ -> error("extra") })
 }
}

fun streamFixture() {
 val key="fixture-hold"
 fun event(field:String, value:String, reason:String="null") =
    """data: {"object":"chat.completion.chunk","id":"a","choices":[{"index":0,"delta":{"$field":"$value"},"finish_reason":$reason}]}"""+"\r\n\r\n"
 fun text(s:String) = event("content",s)
 fun thought(s:String) = event("reasoning_content",s)
 val finish=event("content","","\"stop\"")
 val end="data: [DONE]\n\n"
 val valid=": keep-alive\n\n"+event("role","assistant")+thought("不可见")+text("回答")+text("🙂")+finish+end
 val visible=StringBuilder()
 var cancelled=false
 fun run(s:String, stopAfterFirst:Boolean=false):String {
   visible.clear()
   val bytes=s.byteInputStream()
   val one=object:InputStream() {
     override fun read()=bytes.read()
     override fun read(buf:ByteArray,off:Int,len:Int)=bytes.read(buf,off,minOf(1,len))
   }
   return readDeepSeek(one,key,{cancelled}) { chunk ->
      visible.append(chunk)
      if (stopAfterFirst) cancelled=true
   }
 }
 check(run(valid)=="回答🙂")
 check(visible.toString()=="回答🙂")
 check(run(text("fixture-")+text("ok")+finish+end)=="fixture-ok")
 check(visible.toString()=="fixture-ok")
 for(bad in listOf(valid.removeSuffix(end), text("ok")+end, text("x")+text("a").replace("\"a\"","\"b\"")+finish+end,
    "data: {}\n", "data: "+"a".repeat(65540), valid.replace("\"stop\"","\"length\""),
    valid.replace("assistant","user"),thought("a")+finish+end, text("a")+thought("bad")+finish+end,
    text("ok")+finish+text("b")+end, valid.replace("\"index\":0","\"index\":1"),
    text("ok").trimEnd()+"\n"+finish+end, event("tool_calls","ignored")+finish+end,
    text("x".repeat(50000)).repeat(6)+finish+end)) {
   check(runCatching { run(bad) }.isFailure)
 }
 for (out in listOf(text("fixture-")+text("hold"),text("fixture\\u002dhold"),
     text("fix")+text("ture")+text("-hold"))) {
   check(runCatching { run(out+finish+end) }.isFailure)
   check(visible.isEmpty())
 }
 check(runCatching { run(text("ok:fixture-")+text("hold")+finish+end) }.isFailure)
 check(visible.toString()=="ok:")
 check(runCatching { run(valid, true) }.isFailure && visible.toString()=="回答")
 check(runCatching { run(valid) }.isFailure && visible.isEmpty())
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
        'android/app/src/main/kotlin/org/campusos/campusos/ModelText.kt',
        'android/app/src/main/kotlin/org/campusos/campusos/DeepSeekStream.kt',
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
