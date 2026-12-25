import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['CAMPUS_RUNTIME'];
  test(
    'extracts only local document parts and enforces limits',
    () async {
      final temp = await Directory.systemTemp.createTemp('study_document');
      addTearDown(() => temp.delete(recursive: true));
      final runner = File('${temp.path}/Run.kt');
      await runner.writeAsString(r'''
package org.campusos.campusos
import java.io.ByteArrayOutputStream
import java.util.zip.ZipOutputStream
import java.util.zip.ZipEntry

fun main() {
    val doc = StudyDocumentText
    fun zip(vararg entries:Pair<String,String>):ByteArray {
        val result=ByteArrayOutputStream()
        ZipOutputStream(result).use { out ->
            for ((name,value) in entries) {
                out.putNextEntry(ZipEntry(name))
                out.write(value.toByteArray())
                out.closeEntry()
            }
        }
        return result.toByteArray()
    }
    val word="word/document.xml"
    val xml="<w:p xmlns:w='urn:word'><w:t>题</w:t><w:tab/><w:t>A &amp; B</w:t><w:del><w:t>旧</w:t></w:del></w:p>"
    val input=zip(word to xml,"word/comments.xml" to "<t>skip</t>")
    check(doc.parse(input)==("DOCX" to listOf("题\tA & B")))
    val ppt=zip(
        "ppt/slides/slide1.xml" to "<p><t>甲</t></p>",
        "ppt/slides/slide10.xml" to "<p><t>乙</t></p>",
        "ppt/presentation.xml" to "<p xmlns:q='urn:rel'><sldIdLst><sldId q:id='b'/><sldId q:id='a'/></sldIdLst><ext><section><sldId id='256'/></section></ext></p>",
        "ppt/_rels/presentation.xml.rels" to "<r><Relationship Id='a' Target='slides/slide1.xml'/><Relationship Id='b' Target='slides/slide10.xml'/></r>"
    )
    check(doc.parse(ppt)==("PPTX" to listOf("乙","甲")))
    check(runCatching{doc.parse(zip("ppt/slides/slide1.xml" to "<t>"+"a".repeat(30001)+"</t>"))}.exceptionOrNull() is StudyDocumentText.TooLarge)
    check(doc.parse(("\uFEFF"+"文字").toByteArray()).second.single()=="文字")
    val text="中".repeat(4999)+"🎉  "+"A".repeat(300)+"\t"
    check(doc.parse(text.toByteArray()).second.joinToString("")==text)
    check(runCatching{doc.parse(byteArrayOf(0,1,2))}.isFailure)
    check(runCatching{doc.parse(zip(word to "<!DOCTYPE p><p><t>A</t></p>"))}.isFailure)
    check(runCatching{doc.parse(zip(word to "a".repeat(4200000)))}.exceptionOrNull() is StudyDocumentText.TooLarge)
    check(runCatching{doc.read(ByteArray(doc.maxFile+1).inputStream())}.exceptionOrNull() is StudyDocumentText.TooLarge)
    check(runCatching{doc.parse(zip("../$word" to xml))}.isFailure)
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
        'android/app/src/main/kotlin/org/campusos/campusos/StudyDocumentText.kt',
      ]);
      expect(compile.exitCode, 0, reason: compile.stderr.toString());
      final run = await Process.run('java', [
        '-cp',
        out + (Platform.isWindows ? ';' : ':') + runtime,
        'org.campusos.campusos.RunKt',
      ]);
      expect(run.exitCode, 0, reason: run.stderr.toString());
    },
    skip: compiler == null || runtime == null
        ? 'Kotlin fixtures need CAMPUS_COMPILER and CAMPUS_RUNTIME'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
