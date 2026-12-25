import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['CAMPUS_RUNTIME'];
  test(
    'only fixed unambiguous labels can leave the device',
    () async {
      final dir = await Directory.systemTemp.createTemp('phone_fixture');
      addTearDown(() => dir.delete(recursive: true));
      final runner = File('${dir.path}/Run.kt');
      await runner.writeAsString(r'''
package org.campusos.campusos
fun main() {
    check(PhoneLabels.navigation("课程", null) == "课程")
    check(PhoneLabels.navigation("课程", "提交") == null)
    check(PhoneLabels.navigation("任意私人信息", null) == null)
    check(PhoneLabels.navigation(null, "密码") == null)
    check(PhoneLabels.navigation("更多\n点击", null) == null)
    for (label in listOf("支付","Log in","授权","提交作业","验证码","签到","password","注册")) {
        check(PhoneLabels.blocked(label))
        check(!PhoneLabels.writable(label))
    }
    check(PhoneLabels.writable("搜索"))
    check(!PhoneLabels.writable(""))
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
        'android/app/src/main/kotlin/org/campusos/campusos/PhoneLabels.kt',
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
