import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['CAMPUS_RUNTIME'];
  test(
    'native tools bind every approved exchange and reject ambiguous replies',
    () async {
      final temp = await Directory.systemTemp.createTemp('agent_packet');
      addTearDown(() => temp.delete(recursive: true));
      final runner = File('${temp.path}/Run.kt');
      await runner.writeAsString(r'''
package org.campusos.campusos
import org.json.JSONArray
import org.json.JSONObject

fun main() {
    val allowed="ask,calculate,document,read_page,search"
    val base = mapOf("question" to "比较总价", "provider" to "deepseek","allowed" to allowed,
        "model" to "deepseek-flash", "effort" to "none", "mode" to "agent")
    val request = ModelGrant.Request.parse(base - "effort")!!
    fun packet(args:Map<String,String>) = AgentPacket.create(request,args)
    val first = JSONObject(packet(base).body)
    check(first.getJSONObject("thinking").get("type")=="disabled")
    check(first.getJSONArray("tools").length()==5)
    val narrow=packet(base+("allowed" to "calculate"))
    check(JSONObject(narrow.body).getJSONArray("tools").length()==1 && !narrow.notice.contains("search"))
    for(value in listOf("","ask,ask","search","read_page","bad","search,read_page")){
        check(runCatching { packet(base+("allowed" to value)) }.isFailure)
    }
    check(first.getJSONArray("messages").length()==2)
    val search = base + mapOf("id0" to "call_a","name0" to "search",
        "value0" to "公开报价","result0" to "[1.1] 资料")
    val page = search + mapOf("id1" to "call_b","name1" to "read_page",
        "value1" to "1.1", "result1" to "价格 42 元")
    val follow = page + mapOf("revision0" to "含税价格", "feedback" to "declined")
    val plan = packet(follow)
    val body=JSONObject(plan.body)
    val messages = body.getJSONArray("messages")
    check(body.has("tools") && messages.length()==8)
    for(i in 0..1) {
        val assistant=messages.getJSONObject(2+i*2)
        val call=assistant.getJSONArray("tool_calls").getJSONObject(0)
        val result=messages.getJSONObject(3+i*2)
        check(assistant.get("role")=="assistant" && result.get("role")=="tool")
        check(call.get("id")==follow["id$i"] && call.get("id")==result.get("tool_call_id"))
        check(result.getString("content").endsWith(follow["result$i"]!!))
        check(plan.notice.contains(follow["value$i"]!!) && plan.notice.contains(follow["result$i"]!!))
    }
    check(plan.notice.contains("含税价格") && plan.notice.contains("已取消"))
    check(!JSONObject(packet(follow + ("mode" to "agentFinal")).body).has("tools"))
    for(change in listOf("allowed" to "ask","mode" to "plan","provider" to "qwen","model" to "other",
        "effort" to "high","role" to "system","body" to "{}","id1" to "call_a",
        "result0" to "密码：示例", "revision2" to "遗漏","value1" to "2.1",
        "value1" to "https://example.org", "feedback" to "fake",
        "result1" to "字".repeat(6001))) {
        check(runCatching { packet(follow+change) }.isFailure)
    }
    for(args in listOf(follow-"id0", follow-"name0",follow-"effort",follow-"result1",
        follow+mapOf("result0" to "a".repeat(5000),"result1" to "b".repeat(4000)))) {
        check(runCatching { packet(args) }.isFailure)
    }
    var time = 0L
    val grant=ModelGrant { time }
    val key="demo"+"-fixture"
    for ((provider, models) in mapOf(
        "deepseek" to listOf("deepseek-flash", "deepseek-v4-flash", "deepseek-v4-pro"),
        "kimi" to listOf("kimi-k2.6"),
        "qwen" to listOf("qwen-plus","qwen-flash","qwen3.5-plus","qwen3.5-flash","qwen3.6-plus","qwen3.6-flash")
    )) for (model in models) {
        val pair=mapOf("provider" to provider,"model" to model)
        val plain=pair + ("question" to "报价")
        val text=ModelGrant.Request.parse(plain + ("effort" to "none"),true)!!
        val normal=ModelGrant.Request.parse(plain)!!
        check(normal.body=="""{"model":"$model","messages":[{"role":"user","content":"报价"}]}""")
        val disabled=if(provider=="qwen") """"enable_thinking":false""" else """"thinking":{"type":"disabled"}"""
        check(text.body==normal.body.dropLast(1)+",$disabled}")
        if(provider!="deepseek") {
            check(ModelGrant.Request.parse(plain+("effort" to "high"),true)==null)
            check(ModelGrant.Request.parse(plain+("stream" to true),true)==null)
        }
        for (mode in listOf("agent","agentFinal")) {
            val fields=follow + pair + ("mode" to mode)
            val req=ModelGrant.Request.parse(fields-"effort")!!
            val ticket=AgentPacket.create(req,fields)
            val wire=JSONObject(ticket.body)
            check(wire.getString("model")==model && !wire.has("reasoning_content"))
            if (provider=="qwen") {
                check(!wire.getBoolean("enable_thinking") && !wire.has("thinking"))
                check(wire.has("parallel_tool_calls")==(mode=="agent"))
                if(mode=="agent") check(!wire.getBoolean("parallel_tool_calls"))
            } else check(wire.getJSONObject("thinking").getString("type")=="disabled" &&
                !wire.has("enable_thinking") && !wire.has("parallel_tool_calls"))
            check(wire.has("tools")==(mode=="agent") && wire.has("tool_choice")==(mode=="agent"))
            check(wire.getJSONArray("messages").getJSONObject(5).getString("tool_call_id")=="call_b")
            fun approve()=fields+("key" to grant.approve(req,key,ticket)!!)
            for(pair in listOf("provider" to "openRouter","model" to "other","effort" to "high")) {
                check(!grant.dispatch(approve()+pair){ _,_ -> error("changed") })
            }
            val stopped=approve()
            grant.stopAgent(stopped["key"])
            check(!grant.dispatch(stopped){ _,_ -> error("stopped") })
            check(grant.dispatch(approve()){ verified,_ ->
                check(verified["provider"]==provider && verified["model"]==model && verified["body"]==ticket.body)
            })
        }
    }
    for((provider,model) in listOf("deepseek" to "qwen-plus","kimi" to "kimi-k3","kimi" to "kimi-k2.7-code",
        "bailianPlan" to "qwen-plus","qwen" to "qwen-plus-other","openRouter" to "deepseek-v4-pro")) {
        val fields=base+mapOf("provider" to provider,"model" to model)
        val req=ModelGrant.Request.parse(fields-"effort")!!
        check(runCatching { AgentPacket.create(req,fields) }.isFailure)
    }
    fun issue()=follow+("key" to grant.approve(request,key,plan)!!)
    for(field in follow.keys) check(!grant.dispatch(issue()+(field to "x")){ _,_ -> error("tamper") })
    val late=issue()
    time+=5000
    check(!grant.dispatch(late){ _,_ -> error("expired") })
    val ok=issue()
    check(grant.dispatch(ok){fields,credential->
        check(credential==key && fields["body"]==plan.body && fields["mode"]=="agent" && fields["allowed"]==allowed)
    })
    check(!grant.dispatch(ok){ _,_ -> error("replay") })

    for(mode in listOf("agent","agentFinal")) {
        val fields = follow + ("mode" to mode)
        fun ticket() = grant.approve(request,key,packet(fields))!!
        val cancelled = ticket()
        grant.stopAgent(cancelled)
        check(!grant.dispatch(fields + ("key" to cancelled)){ _,_ -> error("revoked") })
        val next = ticket()
        grant.stopAgent(cancelled)
        grant.stop(next)
        check(grant.dispatch(fields + ("key" to next)){ verified,_ -> check(verified["mode"]==mode) })
    }
    val ordinary = mapOf("provider" to "deepseek","model" to "deepseek-flash","question" to "hello")
    val stream = ModelGrant.Request.parse(ordinary + ("stream" to true),allowEffort=true)!!
    val streamId = grant.approve(stream,key)!!
    grant.stopAgent(streamId)
    check(grant.dispatch(ordinary + mapOf("key" to streamId,"body" to stream.body,"stream" to true)){
        fields,_ -> check(fields["stream"]==true)
    })

    val transfer = AgentTransfer()
    val done = mutableListOf<String>()
    val replies = mutableListOf<(Any?,String?) -> Unit>()
    var aborted = 0
    fun start(id: String) = transfer.start(id, { value,error -> done.add(error ?: value as String) }) { finish ->
        replies.add(finish)
        return@start { aborted++; finish("after abort",null) }
    }
    start("a")
    start("overlap")
    transfer.stop("other")
    check(transfer.busy && aborted==0 && done==listOf("busy") && replies.size==1)
    transfer.stop("a")
    transfer.stop("a")
    check(!transfer.busy && aborted==1 && done.last()=="stopped")
    start("new")
    transfer.stop("a")
    replies.first()("late",null)
    check(transfer.busy && done.size==2)
    replies.last()("fresh",null)
    replies.last()(null,"late")
    transfer.stop("new")
    check(!transfer.busy && aborted==1 && done.last()=="fresh" && done.size==3)
    start("host")
    transfer.cancel()
    transfer.cancel()
    check(done.last()=="stopped" && aborted==2 && !transfer.busy)
    transfer.start("early", { _,e -> check(e=="stopped") }) {
        transfer.cancel()
        return@start { aborted++ }
    }
    check(aborted==3 && !transfer.busy)
    transfer.start("sync", { _,e -> check(e=="busy") }) { finish ->
        finish(null,"busy")
        return@start { error("already finished") }
    }
    transfer.cancel()
    check(!transfer.busy)
    transfer.start("error", { _,e -> check(e=="unavailable") }) { error("send failed") }
    check(!transfer.busy)

    val fn=JSONObject().put("name","calculate").put("arguments","""{"value":"2+2"}""")
    val call=JSONObject().put("id","call_1").put("type","function").put("function",fn)
    val calls=JSONArray().put(call)
    val msg=JSONObject().put("role","assistant").put("tool_calls",calls)
    val choice=JSONObject().put("index",0).put("message",msg).put("finish_reason","tool_calls")
    val root=JSONObject().put("choices",JSONArray().put(choice))
    fun read(propose:Boolean=true)=AgentPacket.response("deepseek",root.toString(),key,propose,allowed)
    check(runCatching { AgentPacket.response("deepseek",root.toString(),key,true,"ask") }.isFailure)
    check(runCatching { AgentPacket.response("openai",root.toString(),key,true,allowed) }.isFailure)
    for(provider in listOf("kimi","qwen")) {
        check(AgentPacket.response(provider,root.toString(),key,true,allowed)==read())
    }
    fun reject() = check(runCatching { read() }.isFailure)
    check(read()==mapOf("name" to "calculate","value" to "2+2","id" to "call_1"))
    fn.put("arguments",""" { "value" : "2\u002b2" } """)
    check(read()["value"]=="2+2")
    fn.put("arguments","""{"value":"2+2"""")
    reject()
    fn.put("arguments","""{"value":"2+2"}}""")
    reject()
    fn.put("arguments","""{"value":"2+2"}""")
    check(runCatching { read(false) }.isFailure)
    calls.put(call)
    reject()
    calls.remove(1)
    for(reason in listOf("length","stop","content_filter")) {
        choice.put("finish_reason",reason)
        reject()
    }
    choice.put("finish_reason","tool_calls")
    for(field in listOf("content","reasoning_content","reasoning","thinking","reasoning_details","refusal")) {
        msg.put(field,"text")
        reject()
        msg.remove(field)
    }
    for(arg in listOf("""{"value":1}""","""{"value":"3","extra":1}""",
        """{"value":"2","value":"3"}""","""{"value":"2"}junk""","{}","{")) {
        fn.put("arguments",arg)
        reject()
    }
    for((name,value) in listOf("ask" to "请提供验证码","read_page" to "https://example.org",
        "search" to "a\nb","search" to key,"calculate" to "x","unknown" to "a")){
        fn.put("name",name).put("arguments",JSONObject().put("value",value).toString())
        reject()
    }
    msg.remove("tool_calls")
    msg.put("content","结果为 4")
    choice.put("finish_reason","stop")
    check(read(false)==mapOf("answer" to "结果为 4"))

    for(model in listOf("gpt-5.4","gpt-5.4-2026-03-05")) for(mode in listOf("agent", "agentFinal")) {
        val fields=follow + mapOf("model" to model,"provider" to "openai","mode" to mode,
            "allowed" to "read_page,search")
        val req=ModelGrant.Request.parse(fields-"effort")!!
        val approval=AgentPacket.create(req,fields)
        val wire=JSONObject(approval.body)
        check(!wire.getBoolean("store") && wire.getString("model")==model)
        check(wire.getJSONObject("reasoning").getString("effort")=="none")
        for(k in listOf("messages","previous_response_id","conversation","include","thinking"))check(!wire.has(k))
        val input=wire.getJSONArray("input")
        check(input.length()==8 && input.getJSONObject(1).getString("content")==req.question)
        for(i in 0..1) {
            val call=input.getJSONObject(2+i*2)
            val output=input.getJSONObject(3+i*2)
            check(call.get("type")=="function_call" && call.get("name")==fields["name$i"])
            check(call.get("call_id")==fields["id$i"] && !call.has("id"))
            check(JSONObject(call.getString("arguments")).get("value")==fields["value$i"])
            check(output.get("type")=="function_call_output" && output.get("call_id")==call.get("call_id"))
            check(output.getString("output").endsWith(fields.getValue("result$i")))
        }
        if(mode=="agent"){
            val tools=wire.getJSONArray("tools")
            check(!wire.getBoolean("parallel_tool_calls") && tools.length()==2)
            for(i in 0..1) {
                val tool=tools.getJSONObject(i)
                check(tool.getBoolean("strict") && tool.get("type")=="function" && !tool.has("function"))
                check(tool.getString("name") in setOf("search","read_page"))
                check(!tool.getJSONObject("parameters").getBoolean("additionalProperties"))
            }
        } else check(!wire.has("tools") && !wire.has("tool_choice") && !wire.has("parallel_tool_calls"))
        fun issue()=fields+("key" to grant.approve(req,key,approval)!!)
        val cancelled=issue()
        grant.stopAgent(cancelled["key"])
        check(!grant.dispatch(cancelled){_,_->error("revoked")})
        for(changed in listOf("model" to "gpt-5.4-pro","provider" to "qwen",
            "id0" to "another","effort" to "high","body" to "{}","store" to "true")) {
            check(!grant.dispatch(issue()+changed){_,_->error("tamper")})
        }
        check(grant.dispatch(issue()){checked,_->check(checked["body"]==approval.body)})
    }
    val item=JSONObject().put("type","function_call").put("id","fc_item").put("call_id","call_real")
        .put("status","completed").put("name","calculate").put("arguments","""{"value":"2+2"}""")
    val response=JSONObject().put("status","completed").put("output",JSONArray().put(item))
    fun parse(propose:Boolean=true,names:String=allowed)=
        AgentPacket.response("openai",response.toString(),key,propose,names)
    check(parse()["id"]=="call_real")
    check(runCatching{parse(false)}.isFailure && runCatching{parse(true,"ask")}.isFailure)
    for(status in listOf("incomplete","failed","in_progress","cancelled")){
        response.put("status",status)
        check(runCatching{parse()}.isFailure)
    }
    response.put("status","completed")
    for((k,v) in listOf("call_id" to "","reasoning_content" to "private","namespace" to "other",
        "content" to "text","arguments" to """{"value":"2","value":"4"}""","status" to "incomplete")){
        val old=item.opt(k)
        item.put(k,v)
        check(runCatching{parse()}.isFailure)
        item.put(k,old)
    }
    val text=JSONObject().put("type","output_text").put("text","answer")
    val finalMessage=JSONObject().put("type","message").put("role","assistant")
        .put("phase","final_answer").put("content",JSONArray().put(text))
    response.getJSONArray("output").put(finalMessage)
    check(runCatching{parse()}.isFailure)
    response.getJSONArray("output").remove(0)
    check(parse(false)==mapOf("answer" to "answer"))
    finalMessage.put("phase","commentary")
    check(runCatching{parse()}.isFailure)
    finalMessage.put("phase","final_answer")
    for(kind in listOf("refusal","reasoning","function_call")){
        text.put("type",kind)
        check(runCatching{parse()}.isFailure)
    }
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
        'android/app/src/main/kotlin/org/campusos/campusos/AgentPacket.kt',
        'android/app/src/main/kotlin/org/campusos/campusos/AgentTransfer.kt',
        'android/app/src/main/kotlin/org/campusos/campusos/ModelGrant.kt',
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
