import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['CAMPUS_RUNTIME'];
  test(
    'archive round trip is bound to the provider, model and account',
    () async {
      final temp = await Directory.systemTemp.createTemp('archive_fixture');
      addTearDown(() => temp.delete(recursive: true));
      final runner = File('${temp.path}/Run.kt');
      await runner.writeAsString(r'''
package org.campusos.campusos
import javax.crypto.KeyGenerator
fun main() {
    val generator = KeyGenerator.getInstance("AES").apply { init(256) }
    val key = generator.generateKey()
    val local = ChatArchiveCipher("cloudflare", "example", "a".repeat(32))
    val sample = "第一节 / 复习笔记".toByteArray()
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
