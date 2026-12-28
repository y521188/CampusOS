import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['WEB_RUNTIME'];
  test(
    'bounded MCP responses and fixed HTTPS destination',
    () async {
      final temp = await Directory.systemTemp.createTemp('campus_fixture');
      addTearDown(() => temp.delete(recursive: true));
      final runner = File('${temp.path}/Run.kt');
      await runner.writeAsString(r'''
package org.campusos.campusos
import org.json.JSONObject
import org.json.JSONArray
import okio.Buffer
fun main() {
    val public=McpHttps.endpoint("https://example.org/api/mcp")
    check(public.host=="example.org")
    check(McpHttps.endpoint("https://example.org").encodedPath=="/")
    fun bad(block:()->Unit) = check(runCatching { block() }.isFailure)
    for (url in listOf("http://example.org/mcp","https://example.org:443/a",
        "https://127.0.0.1/mcp","https://host.local/mcp","https://host/x",
        "https://example.org/../mcp","https://example.org/#jump",
        "https://example.org/?token=x","https://@example.org/",
        public.newBuilder().username("sample").build().toString(),
        "https://example.org/a%2Fb","https://example.org/\nmcp"))
        bad { McpHttps.endpoint(url) }

    val reply="""{"jsonrpc":"2.0","id":1,"result":{"value":"资料"}}"""
    val note="""{"jsonrpc":"2.0","method":"notifications/progress"}"""
    val sse="text/event-stream"
    fun read(body:String,type:String=sse)=McpHttps.decode(Buffer().writeUtf8(body),type,1)
    val events=": start\r\n\r\ndata: $note\r\n\r\nevent: message\ndata:$reply\n\n"
    check(read(events+"data: bad\n\n").getString("value")=="资料")
    check(read(reply,"application/json").getString("value")=="资料")
    val split=reply.replace(",\"result\"",",\ndata: \"result\"")
    check(read("data: $split\n\n").getString("value")=="资料")
    bad { read("data: $reply\n") }
    bad { read("data: $note\n\n") }
    bad { read("data: "+reply.replace(":1,",":2,")+"\n\n") }
    bad { read("x".repeat(262144)+"\n") }
    bad { read(reply+" ".repeat(262145),"application/json") }
    bad { read(reply,"text/html") }
    bad { McpHttps.decode(Buffer().writeByte(255),"application/json",1) }
    // Exercise the actual request builder without opening any socket.
    var inspected=false
    val client=McpHttps(public) { call ->
        val r=call.request()
        check(r.url==public && r.method=="POST" && r.body!!.isOneShot())
        check(r.header("Mcp-Session-Id")=="session-a")
        check(r.header("MCP-Protocol-Version")=="2025-11-25")
        check(r.header("Cookie")==null && r.header("Authorization")==null)
        inspected=true
        throw IllegalStateException()
    }
    bad { client.post(JSONObject(reply),"2025-11-25","session-a") }
    check(inspected)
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
        'android/app/src/main/kotlin/org/campusos/campusos/McpHttps.kt',
        'android/app/src/main/kotlin/org/campusos/campusos/PublicWeb.kt',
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
