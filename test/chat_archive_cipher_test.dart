import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['CAMPUS_RUNTIME'];
  test(
    'archive is bound to its scope and retires pending calls on rebinding',
    () async {
      final temp = await Directory.systemTemp.createTemp('archive_fixture');
      addTearDown(() => temp.delete(recursive: true));
      final runner = File('${temp.path}/Run.kt');
      await runner.writeAsString(r'''
package org.campusos.campusos
import java.util.concurrent.RejectedExecutionException
import javax.crypto.KeyGenerator
fun main() {
    val jobs = ArrayDeque<Runnable>()
    val replies = ArrayDeque<Runnable>()
    fun bind() = ChatArchiveSession({ jobs.add(it) }, { replies.add(it) })
    val old = bind()
    val events = mutableListOf<String?>()
    var writes = 0
    old.submit({ mapOf("revision" to "old") }) { events.add(it?.get("revision") as String?) }
    jobs.removeFirst().run()
    old.submit({ writes++; emptyMap() }) { events.add("queued") }
    old.close()
    old.close()
    check(events == listOf(null, "queued"))
    check(runCatching { old.checkOpen() }.isFailure)
    old.submit({ writes++; emptyMap() }) { check(it == null); events.add("closed") }
    val current = bind()
    current.submit({ mapOf("revision" to "new") }) { events.add(it?.get("revision") as String?) }
    while (jobs.isNotEmpty()) jobs.removeFirst().run()
    while (replies.isNotEmpty()) replies.removeFirst().run()
    current.close()
    check(writes == 0 && events == listOf(null, "queued", "closed", "new"))
    val busy = ChatArchiveSession({ throw RejectedExecutionException() }, { it.run() })
    check(runCatching { busy.submit({ emptyMap() }) { error("duplicate reply") } }
        .exceptionOrNull() is RejectedExecutionException)
    busy.close()

    val generator = KeyGenerator.getInstance("AES").apply { init(256) }
    val key = generator.generateKey()
    val local = ChatArchiveCipher("cloudflare", "example", "a".repeat(32))
    val sample = "第一节 / 复习笔记".toByteArray()
    val domain = listOf("archive1","cloudflare","example","a".repeat(32)).joinToString("\u0000")
    check(local.name == "chat-" + ChatArchiveCipher.digest(domain.toByteArray()))
    val prompts = ChatArchiveCipher("cloudflare", "example", "a".repeat(32), true)
    val saved = prompts.seal(sample,key)
    check(prompts.name != local.name && prompts.open(saved,key).contentEquals(sample))
    for(other in listOf(local,
        ChatArchiveCipher("cloudflare","example","b".repeat(32),true),
        ChatArchiveCipher("cloudflare","other","a".repeat(32),true),
        ChatArchiveCipher("other","example","a".repeat(32),true))) {
        check(other.name != prompts.name)
        check(runCatching { other.open(saved,key) }.isFailure)
    }
    val data = local.seal(sample, key)
    check(!data.contentEquals(local.seal(sample, key)))
    check(ChatArchiveCipher("cloudflare", "example", "a".repeat(32)).open(data, key).contentEquals(sample))
    check(runCatching { local.open(data, generator.generateKey()) }.isFailure)
    check(runCatching { local.open(data.copyOf(8), key) }.isFailure)
    for (other in listOf(
        ChatArchiveCipher("cloudflare", "example", "b".repeat(32)),
        ChatArchiveCipher("cloudflare", "different", "a".repeat(32)),
        ChatArchiveCipher("other", "example", "a".repeat(32))
    )) {
        check(other.name != local.name)
        check(runCatching { other.open(data, key) }.isFailure)
    }
    check(runCatching { local.seal(ByteArray(ChatArchiveCipher.LIMIT+1), key) }.isFailure)
    check(runCatching { local.seal(byteArrayOf(), key) }.isFailure)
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
        'android/app/src/main/kotlin/org/campusos/campusos/ChatArchiveCipher.kt',
        'android/app/src/main/kotlin/org/campusos/campusos/ChatArchiveSession.kt',
      ]);
      expect(compile.exitCode, 0, reason: 'Native fixture compilation failed');
      final run = await Process.run('java', [
        '-cp',
        out + (Platform.isWindows ? ';' : ':') + runtime,
        'org.campusos.campusos.RunKt',
      ]);
      expect(run.exitCode, 0, reason: 'Unexpected archive cipher behavior');
    },
    skip: compiler == null || runtime == null
        ? 'Set CAMPUS_COMPILER and CAMPUS_RUNTIME for Kotlin fixtures'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
