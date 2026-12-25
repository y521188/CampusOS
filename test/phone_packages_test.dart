import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['CAMPUS_RUNTIME'];
  const expected = <String>{
    'com.android.deskclock',
    'com.android.calendar',
    'com.android.calculator2',
    'com.google.android.deskclock',
    'com.google.android.calendar',
    'com.google.android.calculator',
    'com.chaoxing.mobile',
    'com.google.android.keep',
  };
  test('only approved phone targets are queried by package', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final queries = manifest.split('<queries>').last.split('</queries>').first;
    final packages = RegExp(r'<package\s+android:name="([^"]+)"')
        .allMatches(queries);
    expect(packages.map((m) => m.group(1)), unorderedEquals(expected));
    expect(queries, isNot(contains('android.intent.category.LAUNCHER')));
  });
  test(
    'reject unrelated launchers, lookalikes and package prefixes',
    () async {
      final dir = await Directory.systemTemp.createTemp('phone_packages');
      addTearDown(() => dir.delete(recursive: true));
      final runner = File('${dir.path}/Run.kt');
      await runner.writeAsString('''
package org.campusos.campusos
fun main() {
    val approved = setOf("${expected.join('", "')}")
    check(PhonePackages.candidates().toSet() == approved)
    for (pkg in approved) {
        check(pkg in PhonePackages)
        check(pkg + ".other" !in PhonePackages)
        check("fake." + pkg !in PhonePackages)
        check(pkg.uppercase() !in PhonePackages)
    }
    check("org.example.finance" !in PhonePackages)
    check("com.android.settings" !in PhonePackages)
}
''');
      final out = '${dir.path}/bin';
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
        'android/app/src/main/kotlin/org/campusos/campusos/PhonePackages.kt',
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
        ? 'Kotlin toolchain required'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
