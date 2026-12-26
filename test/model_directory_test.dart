import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['WEB_RUNTIME'];
  test(
    'model catalog requests and remembered choices have narrow scopes',
    () async {
      final temp = await Directory.systemTemp.createTemp('model_directory');
      addTearDown(() => temp.delete(recursive: true));
      final runner = File('${temp.path}/Run.kt');
      await runner.writeAsString(r'''
package org.campusos.campusos
fun main() {
 val sample = java.util.UUID.randomUUID().toString()
 val escaped = sample.replace("-", "\\u002d")
 val deep = ModelCatalog.DeepSeek
 val request = deep.request(sample)
 check(request.method == "GET" && request.body == null)
 check(request.url.toString() == "https://api.deepseek.com/models")
 check(request.header("Authorization") == "Bearer " + sample)
 check(ModelCatalog.OpenAI.request(sample).url.toString() == "https://api.openai.com/v1/models")
 val public = ModelCatalog.OpenRouter
 check(public.request("").header("Authorization") == null)
 check(public.request("").url.toString() == "https://openrouter.ai/api/v1/models")
 check(runCatching { public.request(sample) }.isFailure)
 check(runCatching { deep.request("") }.isFailure)
 check(runCatching { deep.request(sample + "\n") }.isFailure)
 val body = """{"data":[{"id":"demo/one","name":"Demo One"},{"id":"demo/one"},
    {"id":"demo-2","display_name":"模型二"},{"id":"demo-3","name":"bad\u202e"},
    {"id":"bad\nvalue"},{"id":"$escaped"},{"id":"demo:4","name":"$sample"},
    {"id":"sk-invalid"},{"id":1},null,{"id":""}]}"""
 val rows = deep.parse(body, sample)
 check(rows.map { it["name"] } == listOf("Demo One","模型二","demo-3","demo:4"))
 check(rows.first()["id"] == "demo/one")
 check(runCatching { deep.parse("""{"error":{},"data":[]}""", sample) }.isFailure)
 check(public.parse("""{"data":[]}""","").isEmpty())
 val pair = mapOf("provider" to "cloudflare","model" to "@example/demo")
 check(ModelCatalog.preference(pair) == pair)
 for (bad in listOf(pair + ("account" to "private"),pair + ("key" to sample),
     pair + ("provider" to "other"),pair + ("provider" to "gemini"),pair + ("model" to "SK-invalid"))) {
    check(runCatching { ModelCatalog.preference(bad) }.isFailure)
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
        'android/app/src/main/kotlin/org/campusos/campusos/ModelGrant.kt',
        'android/app/src/main/kotlin/org/campusos/campusos/ModelCatalog.kt',
      ]);
      expect(compile.exitCode, 0, reason: 'Native fixture compilation failed');
      final run = await Process.run('java', [
        '-cp',
        out + (Platform.isWindows ? ';' : ':') + runtime,
        'org.campusos.campusos.RunKt',
      ]);
      expect(run.exitCode, 0, reason: 'Unexpected native catalog result');
    },
    skip: compiler == null || runtime == null
        ? 'Set CAMPUS_COMPILER and WEB_RUNTIME for Kotlin fixtures'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
