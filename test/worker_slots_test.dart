import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['CAMPUS_RUNTIME'];
  test(
    'Android limits independent requests and revokes each exact worker',
    () async {
      final dir = await Directory.systemTemp.createTemp('workerSlots');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/Run.kt');
      await file.writeAsString(r'''
package org.campusos.campusos

fun main(){
    val slots = RequestSlots()
    val ordinary=slots.take(false)!!
    check(slots.take(true)==null && slots.take(false)==null)
    slots.release(ordinary)
    val first=slots.take(true)!!
    val second=slots.take(true)!!
    val third=slots.take(true)!!
    check(slots.take(true)==null && slots.take(false)==null)
    slots.release(first)
    val replacement=slots.take(true)!!
    slots.release(first)
    check(slots.take(true)==null)
    for (slot in listOf(second,third,replacement)) slots.release(slot)
    check(slots.take(false)!=null)

    var clock=0L
    val source=mapOf("provider" to "deepseek","model" to "deepseek-flash",
        "question" to "费用", "account" to null, "effort" to "high")
    fun parse(args: Map<String,String?>) = ModelGrant.Request.parse(args,true)!!
    val group=WorkerSlots{ clock }
    val secret="test"+"-fixture"
    val replies=mutableListOf<String>()
    val aborts=mutableListOf<String>()
    val finish=mutableMapOf<String,(Any?, String?)->Unit>()
    fun approve(fields:Map<String,String?> = source) =
        fields+("key" to group.approve(parse(fields),secret)!!)
    fun send(args:Map<String,String?>){
        val id=args.getValue("key")!!
        group.send(args,{value,error->replies+=error?:value.toString()}){fields,credential,callback ->
            check(fields["body"]==parse(args).body && fields["key"]==null)
            check(credential==secret)
            finish[id]=callback
            val abort: () -> Unit = { aborts+=id }
            abort
        }
    }
    fun reject(fields:Map<String,String?>){
        val count=replies.size
        send(fields)
        check(replies.size==count+1 && replies.last()=="denied")
    }
    for (key in listOf("question","provider","model","account","effort","mode","body","stream")){
        val fields=approve()
        reject(fields + (key to "tampered"))
        reject(fields)
    }
    val old=approve()
    clock+=5000
    reject(old)
    val cancelled=approve()
    group.stop(cancelled["key"])
    reject(cancelled)
    group.cancel()
    val a=approve()
    send(a)
    reject(a)
    check(group.busy && group.approve(parse(source+("model" to "deepseek-v4-pro")),secret)==null)
    check(group.approve(parse(source+("effort" to "none")),secret)==null)
    val b=approve(source+("question" to "安排"))
    group.stop(old["key"])
    send(b)
    val c=approve(source+("question" to "建议"))
    send(c)
    check(finish.size==3 && group.approve(parse(source),secret)==null)
    group.stop(b["key"])
    check(aborts==listOf(b["key"]) && replies.last()=="stopped")
    val d=approve()
    send(d)
    finish.getValue(b.getValue("key")!!)("late",null)
    check("late" !in replies && group.approve(parse(source),secret)==null)
    finish.getValue(a.getValue("key")!!)("current",null)
    check(replies.last()=="current")
    group.cancel()
    check(!group.busy && aborts.toSet()==setOf(b["key"], c["key"], d["key"]))
    val e=approve(source+("model" to "deepseek-v4-pro"))
    group.send(e,{_,error -> check(error=="unavailable")}) {_,_,_->throw IllegalStateException()}
    check(!group.busy)
}
''');
      const path = 'android/app/src/main/kotlin/org/campusos/campusos';
      final out = '${dir.path}/out';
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
        file.path,
        '$path/WorkerSlots.kt',
        '$path/AgentTransfer.kt',
        '$path/ModelGrant.kt',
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
        ? 'Set CAMPUS_COMPILER and CAMPUS_RUNTIME'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
