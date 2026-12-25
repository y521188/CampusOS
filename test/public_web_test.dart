import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['WEB_RUNTIME'];
  test(
    'public DNS only, isolated HTTPS, bounded citations and plain text',
    () async {
      final temp = await Directory.systemTemp.createTemp('web_fixture');
      addTearDown(() => temp.delete(recursive: true));
      final runner = File('${temp.path}/Run.kt');
      await runner.writeAsString(r'''
package org.campusos.campusos
import java.net.InetAddress

fun main() {
    for (ip in listOf("127.0.0.1","192.168.1.1","100.64.0.1","198.18.0.1","169.254.1.1","255.255.255.255",
                      "172.16.1.10","10.0.0.1","::1","fc00::1","2001:2::1","fe80::1234","::ffff:127.0.0.1")) {
        check(!PublicWeb.external(InetAddress.getByName(ip)))
    }
    check(PublicWeb.external(InetAddress.getByName("8.8.8.8")))
    check(PublicWeb.external(InetAddress.getByName("192.0.78.24")))
    check(!PublicWeb.external(InetAddress.getByName("192.0.2.1")))
    for (key in listOf("sessionid","jsessionid","pwd","credential","access_token","apiKey")) {
        check(PublicWeb.page("https://example.org/?$key=example") == null)
        check(runCatching { PublicWeb.destination("you","$key=example") }.isFailure)
    }
    check(PublicWeb.page("https://example.org/?monkey=blue") != null)
    for (url in listOf("http://example.org","https://local","https://example.org:444",
                       java.net.URI("https","sample","example.org",-1,"/",null,null).toASCIIString(),
                       "https://a.local","https://127.0.0.1",
                       "https://example.org/?%2574oken=private","https://example.org/?sig=test","https://example.org/?s%69d=test",
                       "https://example.org/?Authorization=test",
                       "https://example.org/?token=test","https://example.org/a%0db")) {
        check(PublicWeb.page(url)==null)
    }
    check(runCatching{ PublicWeb.destination("duck","a\nb") }.isFailure)
    check(runCatching{ PublicWeb.destination("duck","a".repeat(201)) }.isFailure)
    val page=PublicWeb.destination("read","https://example.org/path#private")
    check(page.fragment==null)
    val raw="<title>例子</title><nav>菜单</nav><main>正文<script>hidden</script><form>private</form></main>"
    check(PublicWeb.parse("read",page,raw).single()["text"]=="正文")
    val search=PublicWeb.destination("duck","A&B")
    check(search.queryParameter("q")=="A&B")
    val hit="""<div class="result"><a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.org">文献</a><a class="result__snippet">摘录</a></div>"""
    check(PublicWeb.parse("duck",search,hit+hit).single()["text"]=="摘录")
    check(PublicWeb.parse("duck",search,hit.replace("//duckduckgo.com","")).single()["url"]=="https://example.org/")
    check(PublicWeb.parse("read",page,"字".repeat(13999)+"🌍",true).single()["text"]!!.length==13999)
    val publicSearch = PublicWeb.destination("you","calculus & limits")
    check(publicSearch.host=="api.you.com" && publicSearch.encodedPath=="/v1/agents/search")
    check(publicSearch.queryParameterNames==setOf("query","count"))
    check(publicSearch.queryParameter("query")=="calculus & limits")
    check(publicSearch.queryParameter("count")=="6")
    val you="""{"results":{"web":[{"url":"https://example.org/","title":"示例","snippets":["资料"]}]}}"""
    check(PublicWeb.parse("you",publicSearch,you).single()["text"]=="资料")
}
''');
      final out = '${temp.path}/out';
      final result = await Process.run('java', [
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
        'android/app/src/main/kotlin/org/campusos/campusos/PublicWeb.kt',
      ]);
      expect(result.exitCode, 0, reason: 'Web fixture compilation failed');
      final check = await Process.run('java', [
        '-cp',
        out + (Platform.isWindows ? ';' : ':') + runtime,
        'org.campusos.campusos.RunKt',
      ]);
      expect(
        check.exitCode,
        0,
        reason: 'Unexpected public URL or source handling',
      );
    },
    skip: compiler == null || runtime == null
        ? 'Set CAMPUS_COMPILER and WEB_RUNTIME with Kotlin, OkHttp, Okio, Jsoup and JSON'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
