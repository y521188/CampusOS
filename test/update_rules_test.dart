import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['CAMPUS_RUNTIME'];
  test(
    'update schedule, stable versions and GitHub asset redirects',
    () async {
      final dir = await Directory.systemTemp.createTemp('updates');
      addTearDown(() => dir.delete(recursive: true));
      final run = File('${dir.path}/Run.kt');
      await run.writeAsString(r'''
package org.campusos.campusos
import java.net.URL
fun main() {
 check(due(1,0) && due(1,2) && due(120001,1) && !due(120000,1))
 check(newer("1.10.0","1.9.9") && !newer("1.0.0","1.0.0") && !newer("1.9.9","2.0.0"))
 check(runCatching { newer("2.0.0-beta","1.0.0") }.isFailure)
 val cdn="release-assets.githubusercontent.com"
 check(trustedAsset(URL("https://$cdn/a")))
 for (bad in listOf("http://$cdn","https://$cdn.evil","https://$cdn:444","https://user@$cdn"))
  check(!trustedAsset(URL(bad)))
}
''');
      final build = await Process.run('java', [
        '-cp',
        compiler!,
        'org.jetbrains.kotlin.cli.jvm.K2JVMCompiler',
        '-no-stdlib',
        '-no-reflect',
        '-classpath',
        runtime!,
        '-d',
        dir.path,
        run.path,
        'android/app/src/main/kotlin/org/campusos/campusos/UpdateRules.kt',
      ]);
      expect(build.exitCode, 0, reason: build.stderr.toString());
      final result = await Process.run('java', [
        '-cp',
        dir.path + (Platform.isWindows ? ';' : ':') + runtime,
        'org.campusos.campusos.RunKt',
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
    },
    skip: compiler == null || runtime == null,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
