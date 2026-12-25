import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['CAMPUS_RUNTIME'];
  test(
    'dictation uses fresh consent and ignores stale Android callbacks',
    () async {
      final dir = await Directory.systemTemp.createTemp('dictation');
      addTearDown(() => dir.delete(recursive: true));
      const sources = {
        'Manifest': '''package android
object Manifest { object permission { const val RECORD_AUDIO = "audio" } }
object R { object style { const val Theme_DeviceDefault_Light_Dialog_Alert=1 } }
''',
        'Package': '''package android.content.pm
object PackageManager { const val PERMISSION_GRANTED = 0 }
''',
        'Intent': '''package android.content
class Intent(action:String) { fun putExtra(key:String,value:Any) {} }
''',
        'Os': '''package android.os
object Looper { fun getMainLooper() = this }
object Build { object VERSION { var SDK_INT = 35 } }
object SystemClock { var now = 100L; fun elapsedRealtime() = now }
class Handler(loop:Looper) {
 companion object { lateinit var task:Runnable }
 fun postDelayed(r:Runnable,ms:Long) { task=r }
 fun removeCallbacks(r:Runnable) {}
}
class Bundle { fun getStringArrayList(key:String)=arrayListOf("测试") }
''',
        'Host': '''package android.app
class Activity {
 val isFinishing=false
 val isDestroyed=false
 var permission=1
 var requests=0
 fun hasWindowFocus()=true
 fun checkSelfPermission(name:String)=permission
 fun requestPermissions(list:Array<String>,code:Int) { requests++ }
}
class AlertDialog {
 companion object { lateinit var approve:(Any,Int)->Unit; lateinit var close:(Any)->Unit }
 class Builder(a:Activity,theme:Int) {
  fun setTitle(s:String)=this
  fun setMessage(s:String)=this
  fun setNegativeButton(s:String,f:Any?)=this
  fun setPositiveButton(s:String,f:(Any,Int)->Unit)=apply { approve=f }
  fun setOnDismissListener(f:(Any)->Unit)=apply { close=f }
  fun create()=AlertDialog()
 }
 fun dismiss()=close(this)
 fun show() {}
}
''',
        'Speech': '''package android.speech
import android.os.Bundle
import android.app.Activity
import android.content.Intent
object RecognizerIntent {
 const val ACTION_RECOGNIZE_SPEECH="listen"
 const val EXTRA_LANGUAGE_MODEL="model"
 const val LANGUAGE_MODEL_FREE_FORM="free"
 const val EXTRA_LANGUAGE="language"
 const val EXTRA_PARTIAL_RESULTS="partial"
 const val EXTRA_MAX_RESULTS="max"
 const val EXTRA_PREFER_OFFLINE="offline"
}
interface RecognitionListener {
 fun onReadyForSpeech(params:Bundle?)
 fun onRmsChanged(rmsdB:Float)
 fun onPartialResults(partialResults:Bundle?)
 fun onResults(results:Bundle?)
 fun onError(error:Int)
 fun onEndOfSpeech()
 fun onBeginningOfSpeech()
 fun onBufferReceived(buffer:ByteArray?)
 fun onEvent(eventType:Int,params:Bundle?)
}
class SpeechRecognizer(val local:Boolean) {
 companion object {
  const val RESULTS_RECOGNITION="result"
  const val ERROR_NO_MATCH=1
  const val ERROR_SPEECH_TIMEOUT=2
  const val ERROR_INSUFFICIENT_PERMISSIONS=3
  const val ERROR_RECOGNIZER_BUSY=4
  const val ERROR_AUDIO=5
  var device=true
  var system=true
  val log=mutableListOf<SpeechRecognizer>()
  fun isOnDeviceRecognitionAvailable(a:Activity)=device
  fun isRecognitionAvailable(a:Activity)=system
  fun createOnDeviceSpeechRecognizer(a:Activity)=SpeechRecognizer(true)
  fun createSpeechRecognizer(a:Activity)=SpeechRecognizer(false)
 }
 lateinit var listener:RecognitionListener
 var destroyed=false
 var stopped=false
 fun setRecognitionListener(l:RecognitionListener) { listener=l }
 fun startListening(intent:Intent) { log.add(this) }
 fun stopListening() { stopped=true }
 fun cancel() {}
 fun destroy() { destroyed=true }
}
''',
        'Flutter': '''package io.flutter.plugin.common
class BinaryMessenger
class Call(val method:String,val arguments:Int)
class MethodChannel(b:BinaryMessenger,s:String) {
 class Result {
  var data:Map<*,*>?=null
  fun success(value:Any?) { check(data==null); data=value as? Map<*,*> }
  fun error(s:String,a:Any?,b:Any?) { error(s) }
  fun notImplemented() { error("unexpected") }
 }
 companion object { lateinit var handler:(Call,Result)->Unit }
 fun setMethodCallHandler(f:(Call,Result)->Unit) { handler=f }
 fun invokeMethod(s:String,args:Any) {}
}
''',
        'Run': '''package org.campusos.campusos
import android.app.*
import android.os.*
import android.speech.SpeechRecognizer as SR
import io.flutter.plugin.common.*
fun main() {
 val host=Activity()
 val input=Dictation(host)
 input.bind(BinaryMessenger())
 fun call(id:Int,action:String="begin")=MethodChannel.Result().also {
  MethodChannel.handler(Call(action,id),it)
 }
 fun grant() { AlertDialog.approve(host,0); AlertDialog.close(host) }
 check(call(1).data?.get("status")=="permission" && host.requests==1 && SR.log.isEmpty())
 host.permission=0
 val first=call(2)
 val old=SR.log.single()
 check(old.local && call(3).data?.get("status")=="busy")
 call(2,"cancel")
 check(old.destroyed && first.data?.get("status")=="cancelled")
 val current=call(4)
 old.listener.onResults(Bundle())
 call(2,"cancel")
 check(current.data==null)
 call(4,"finish")
 check(SR.log.last().stopped)
 SR.log.last().listener.onResults(Bundle())
 check(current.data?.get("text")=="测试" && SR.log.last().destroyed)
 val failure=call(5)
 SR.log.last().listener.onError(12)
 check(failure.data?.get("status")=="localFailed" && SR.log.size==3)
 check(call(6).data?.get("status")=="confirm")
 grant()
 SystemClock.now+=31000
 check(call(7).data?.get("status")=="confirm")
 grant()
 input.pause()
 check(call(8).data?.get("status")=="confirm")
 grant()
 val system=call(9)
 check(!SR.log.last().local && SR.log.size==4)
 input.pause()
 check(SR.log.last().destroyed && system.data?.get("status")=="cancelled")
 check(call(10).data?.get("status")=="confirm")
 grant()
 val timeout=call(11)
 Handler.task.run()
 check(timeout.data?.get("status")=="timeout")
 check(call(12).data?.get("status")=="confirm")
 input.pause()
 SR.system=false
 check(call(13).data?.get("status")=="unavailable")
}
''',
      };
      for (final e in sources.entries) {
        await File('${dir.path}/${e.key}.kt').writeAsString(e.value);
      }
      final out = '${dir.path}/out';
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
        for (final name in sources.keys) '${dir.path}/$name.kt',
        'android/app/src/main/kotlin/org/campusos/campusos/Dictation.kt',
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
        ? 'Set CAMPUS_COMPILER and CAMPUS_RUNTIME for Kotlin fixtures'
        : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
