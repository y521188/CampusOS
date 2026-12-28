import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['WEB_RUNTIME'];
  test(
    'MCP handshake pagination calls validation and errors',
    () async {
      final temp = await Directory.systemTemp.createTemp('campus_fixture');
      addTearDown(() => temp.delete(recursive: true));
      final runner = File('${temp.path}/Run.kt');
      await runner.writeAsString(r'''
package org.campusos.campusos
import org.json.JSONObject
import org.json.JSONArray
fun main() {
    val events = mutableListOf<String>()
    val hello = JSONObject("""{"protocolVersion":"2025-11-25","capabilities":{"tools":{}}}""")
    val tools = JSONObject("""{"tools":[{"name":"lookup","inputSchema":{"type":"object","properties":{"q":{"type":"string"},"n":{"type":"integer"}},"required":["q"]}}],"nextCursor":"next"}""")
    val final = JSONObject("""{"tools":[]}""")
    val reply = JSONObject("""{"content":[{"type":"text","text":"result"}]}""")
    val client = McpProtocol { message, version, sid ->
        val method = message.getString("method")
        events.add(method)
        if (method == "initialize") {
            check(version == null && sid == null)
            McpProtocol.Reply(hello,"local-session")
        } else {
            check(version == "2025-11-25" && sid == "local-session")
            val res = when(method) {
                "notifications/initialized" -> {check(!message.has("id")); null}
                "tools/list" -> if(message.getJSONObject("params").has("cursor")) final else tools
                "tools/call" -> {
                    val args = message.getJSONObject("params")
                    check(args.getString("name") == "lookup")
                    check(args.getJSONObject("arguments").get("q")=="word")
                    reply
                }
                else -> error("unwanted request")
            }
            McpProtocol.Reply(res,null)
        }
    }
    val rows = client.connect()
    check(rows.single()["name"]=="lookup")
    check(events == listOf("initialize","notifications/initialized","tools/list","tools/list"))
    fun reject(block:()->Unit) = check(runCatching { block() }.isFailure)
    reject { client.connect() }
    reject { client.invoke("missing",mapOf("q" to "word")) }
    reject { client.invoke("lookup",emptyMap<String,String>()) }
    for (bad in listOf("password=x","token:x","密码：示例","a\nb",false,123,1.2))
        reject { client.invoke("lookup",mapOf("q" to bad)) }
    for (bad in listOf("1",false,1.5))
        reject { client.invoke("lookup",mapOf("q" to "word","n" to bad)) }
    check(events.size==4)
    check(client.invoke("lookup",mapOf("q" to "word","n" to 3))=="result")
    reply.put("isError",true)
    reject { client.invoke("lookup",mapOf("q" to "word")) }
    reply.put("isError",false).getJSONArray("content").getJSONObject(0).put("text","local-session")
    reject { client.invoke("lookup",mapOf("q" to "word")) }
    check(events.count {it=="tools/call"} == 3)
    val msg=JSONObject("""{"jsonrpc":"2.0","id":1,"result":{"text":"ok"}}""")
    check(McpProtocol.envelope(msg.toString(),1)!!.getString("text")=="ok")
    reject { McpProtocol.envelope(msg.toString(),2) }
    reject { McpProtocol.envelope(msg.put("error","bad").toString(),1) }
    check(McpProtocol.envelope("""{"jsonrpc":"2.0","method":"notifications/progress"}""",1)==null)
    reject { McpProtocol { _,_,_->McpProtocol.Reply(hello,"bad\nid") }.connect() }
    reject { McpProtocol { _,_,_->McpProtocol.Reply(hello.put("protocolVersion","bad"),null) }.connect() }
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
        'android/app/src/main/kotlin/org/campusos/campusos/McpProtocol.kt',
      ]);
      expect(build.exitCode, 0, reason: 'Native fixture compilation failed');
      final result = await Process.run('java', [
        '-cp',
        out + (Platform.isWindows ? ';' : ':') + runtime,
        'org.campusos.campusos.RunKt',
      ]);
      expect(result.exitCode, 0, reason: 'Unexpected protocol behavior');
    },
    skip: compiler == null || runtime == null
        ? 'Configure Kotlin fixture dependencies'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
