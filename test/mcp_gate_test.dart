import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['WEB_RUNTIME'];
  test(
    'MCP approval freezes one operation and stops expired or detached calls',
    () async {
      final temp = await Directory.systemTemp.createTemp('gate_fixture');
      addTearDown(() => temp.delete(recursive: true));
      final runner = File('${temp.path}/Run.kt');
      await runner.writeAsString(r'''
package org.campusos.campusos

import okhttp3.*
import org.json.*

fun main() {
    var clock=0L
    var seq=0
    val sent=mutableListOf<String>()
    val client=OkHttpClient()
    val endpoint="https://tools.example.org/api"
    fun socket()=client.newCall(Request.Builder().url(endpoint).build())
    lateinit var started:(Call)->Unit
    lateinit var last:Call
    val gate=McpGate({clock}) { url, begin ->
        check(url.toString()==endpoint)
        started=begin
        McpProtocol { message,_,_ ->
            last=socket()
            begin(last) // Never execute a network operation.
            val method=message.getString("method")
            sent.add(method)
            val result=when(method) {
                "initialize" -> JSONObject("""{"protocolVersion":"2025-11-25","capabilities":{"tools":{}}}""")
                "notifications/initialized" -> null
                "tools/list" -> JSONObject("""{"tools":[{"name":"lookup","description":"fake\u202etool","inputSchema":{"type":"object","properties":{"q":{"type":"string"}},"required":["q"]}},{"name":"submit_assignment","inputSchema":{"type":"object"}}]}""")
                "tools/call" -> {
                    val params=message.getJSONObject("params")
                    check(params.getString("name")=="lookup")
                    check(params.getJSONObject("arguments").getString("q")=="approved")
                    JSONObject("""{"content":[{"type":"text","text":"ok"}]}""")
                }
                else -> error("unexpected")
            }
            McpProtocol.Reply(result,"private-session")
        }
    }
    fun reject(block:()->Unit)=check(runCatching{block()}.isFailure)
    fun list(url:String=endpoint)=gate.prepare("list",mapOf("id" to ++seq,"url" to url))
    fun invoke(key:String, args:Map<String,Any> = mapOf("q" to "approved"), name:String="lookup")=
        gate.prepare("call",mapOf("id" to ++seq,"connection" to key,"fields" to args,"name" to name))
    fun connect():String{
        val job=list()
        check(job.preview.contains(endpoint) && !job.preview.contains("private-session"))
        gate.approve(job)
        val data=gate.execute(job) as Map<*,*>
        check(gate.finish(job,true))
        check(data.keys==setOf("connection","tools") && !data.toString().contains("private-session"))
        check(!data.toString().contains('\u202e'))
        return data["connection"] as String
    }
    reject { list("http://127.0.0.1/") }
    val first=list()
    reject { gate.execute(first) }
    reject { list() }
    gate.finish(first,false)
    reject { gate.approve(first) }
    reject { gate.prepare("list",mapOf("url" to endpoint,"id" to first.id)) }
    val late=list()
    clock+=60000
    reject { gate.approve(late) }
    gate.finish(late,false)
    check(sent.isEmpty())
    val listing=list()
    gate.approve(listing)
    gate.forget()
    reject { gate.execute(listing) }
    check(sent.isEmpty())
    val key=connect()
    check(sent==listOf("initialize","notifications/initialized","tools/list"))
    reject { invoke("fake") }
    reject { invoke(key,name="unknown") }
    reject { invoke(key,mapOf("q" to "password: secret")) }
    reject { invoke(key,emptyMap(),"submit_assignment") }
    val fields=mutableMapOf<String,Any>("q" to "approved")
    val denied=invoke(key,fields)
    gate.finish(denied,false)
    reject { gate.execute(denied) }
    val job=invoke(key,fields)
    fields["q"]="different"
    check(job.preview.contains(endpoint) && job.preview.contains("lookup") &&
        job.preview.contains("""{"q":"approved"}""") && !job.preview.contains("fake"))
    gate.approve(job)
    reject { gate.approve(job) }
    check(gate.execute(job)=="ok")
    reject { gate.execute(job) }
    check(gate.finish(job,true) && sent.size==4)
    val cancelled=invoke(key)
    gate.approve(cancelled)
    gate.execute(cancelled)
    gate.finish(cancelled,false)
    check(last.isCanceled())
    reject { invoke(key) }
    val stale=started
    val current=connect()
    check(current!=key)
    val active=invoke(current)
    gate.approve(active)
    gate.forget(key)
    val other=socket()
    reject { stale(other) }
    check(other.isCanceled() && gate.live(active) && !gate.finish(cancelled,true))
    clock+=25000
    reject { gate.execute(active) }
    gate.finish(active,false)
    val expired=connect()
    clock+=299999
    val pending=invoke(expired)
    clock++
    reject { gate.approve(pending) }
    gate.finish(pending,false)
    reject { invoke(expired) }
    val detached=invoke(connect())
    gate.approve(detached)
    gate.forget()
    reject { gate.execute(detached) }
    gate.finish(detached,false)
    check(sent.count{it=="tools/call"}==2)
}
''');
      final out = '${temp.path}/out';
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
        for (final name in ['McpGate', 'McpHttps', 'McpProtocol', 'PublicWeb'])
          'android/app/src/main/kotlin/org/campusos/campusos/$name.kt',
      ]);
      expect(
        build.exitCode,
        0,
        reason: 'Native gate fixture compilation failed',
      );
      final run = await Process.run('java', [
        '-cp',
        out + (Platform.isWindows ? ';' : ':') + runtime,
        'org.campusos.campusos.RunKt',
      ]);
      expect(
        run.exitCode,
        0,
        reason: 'Gate accepted stale or unapproved operation',
      );
    },
    skip: compiler == null || runtime == null
        ? 'Configure Kotlin fixture dependencies'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
