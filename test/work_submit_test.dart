import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final compiler = Platform.environment['CAMPUS_COMPILER'];
  final runtime = Platform.environment['CAMPUS_RUNTIME'];
  test(
    'exercise native confirmation with a stub browser, port and clock',
    () async {
      final temp = await Directory.systemTemp.createTemp('work_gate');
      addTearDown(() => temp.delete(recursive: true));
      await File('${temp.path}/Clock.kt').writeAsString(r"""
package android.os
object Looper { fun getMainLooper()=this; fun myLooper()=this }
object SystemClock { var ms = 100L; fun elapsedRealtime() = ms }
class Handler(looper: Looper) {
 companion object { var timeout:Runnable?=null }
 fun postDelayed(job:Runnable,delay:Long) { timeout=job }
 fun removeCallbacks(job:Runnable) { timeout=null }
}
""");
      await File('${temp.path}/Web.kt').writeAsString(r"""
package android.webkit
class WebView {
 val url:String?="https://www.icourse163.org/work"
 val isAttachedToWindow=true
 val isShown=true
 var focused=true
 fun hasWindowFocus()=focused
 val context=this
 val assets=this
 fun open(name:String)="static read".byteInputStream()
 lateinit var callback: (String?)->Unit
 fun evaluateJavascript(source:String,complete:(String?)->Unit){check(source=="static read");callback=complete}
}
""");
      await File('${temp.path}/Run.kt').writeAsString(r"""
package org.campusos.campusos
import android.webkit.WebView
import android.os.*
import org.json.JSONObject
fun main() {
 val target=WorkSubmission.Target("me","course","work","https://www.icourse163.org/work/send")
 val proof=JSONObject().put("campus","mooc").put("action",target.action).put("title","title")
    .put("ids",listOf("me","course","work")).put("answers",listOf(listOf("answer1","yes")))
 val raw=JSONObject().put("state","preview").put("snapshot",proof.toString()).toString()
 for(test in listOf("ok","wronguser","changed","expired","focus","cancel","timeout","unknown","unregistered")){
  val web=WebView()
  val gate=WorkSubmission("mooc",{web}){true}
  var sent=0
  var active=target
  val port=object:WorkSubmission.VerifiedPort{
   override fun current()=active
   override fun sendIfCurrent(target:WorkSubmission.Target, approved: WorkSubmission.Preview, expiresAtElapsedMs:Long):WorkSubmission.Result{
    sent++
    check(approved.answers.single()==Pair("answer1","yes"))
    if(test=="unknown") error("lost")
    return WorkSubmission.Result.REQUESTED
   }
  }
  var preview:WorkSubmission.Preview?=null
  if(test=="unregistered"){gate.prepare(null){check(it==null)};check(sent==0);continue}
  gate.prepare(port){preview=it}
  web.callback(raw)
  check(preview!=null)
  var result:WorkSubmission.Result?=null
  gate.confirm(preview!!){result=it}
  // Replaying a click while the second snapshot is pending cannot cancel
  // the first request or dispatch another one.
  gate.confirm(preview!!){check(it==WorkSubmission.Result.BLOCKED)}
  when(test){
   "wronguser"->active=target.copy(account="someone")
   "expired"->SystemClock.ms+=61000
   "focus"->web.focused=false
   "cancel"->gate.invalidate()
   "timeout"->Handler.timeout!!.run()
  }
  web.callback(if(test=="changed")raw.replace("yes","no") else raw)
  check(result==when(test){"ok"->WorkSubmission.Result.REQUESTED;"unknown"->WorkSubmission.Result.UNKNOWN;else->WorkSubmission.Result.BLOCKED})
  gate.confirm(preview!!){check(it==WorkSubmission.Result.BLOCKED)}
  check(sent==if(test=="ok"||test=="unknown")1 else 0)
  if(sent==1){
   active=target.copy(action=target.action+"?new=1")
   var rejected=false
   gate.prepare(port){rejected=it==null}
   check(rejected && sent==1)
   active=target.copy(work="next")
   var next:WorkSubmission.Preview?=null
   gate.prepare(port){next=it}
   val nextProof=JSONObject(proof.toString()).put("ids",listOf("me","course","next"))
   val nextRaw=JSONObject().put("state","preview").put("snapshot",nextProof.toString()).toString()
   web.callback(nextRaw)
   check(next!=null && sent==1)
   gate.confirm(preview!!){check(it==WorkSubmission.Result.BLOCKED)}
   gate.confirm(next!!){result=it}
   web.callback(nextRaw)
   check(sent==2)
  }
 }
 println("9 native confirmation cases passed")
}
""");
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
        for (final name in ['Clock', 'Web', 'Run']) '${temp.path}/$name.kt',
        'android/app/src/main/kotlin/org/campusos/campusos/WorkSubmission.kt',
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
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'read-only snapshots bind the document, user, assignment and exact text',
    () async {
      final result = await Process.run(
        'node',
        [
          '-e',
          r"""
const assert=require('node:assert/strict');
const source=require('node:fs').readFileSync('android/app/src/main/assets/confirm-work.js','utf8');
function fixture(hostname){
  const page={},visible={getClientRects:()=>[1]};
  const location={protocol:'https:',hostname,port:'',origin:'https://'+hostname,href:'https://'+hostname+'/work'};
  const ids={'data-user-id':'me','data-course-id':'math','data-work-id':'a'};
  let count=0;
  const input={...visible,type:'textarea',name:'answer1',hasAttribute:()=>false,value:'x/y "abc" 中文'};
  const button={...visible,type:'submit',innerText:'提交作业',hasAttribute:()=>false};
  const form={...visible,method:'post',action:location.origin+'/work/send',
    querySelector:q=>q.startsWith('h1')?{innerText:'一元函数'}:{innerText:'未提交'},
    getAttribute:name=>ids[name],elements:[input,button],checkValidity:()=>true,
    requestSubmit:b=>{assert.equal(b,button);count++}};
  page.top=page;
  const context={URL,location,window:page,performance:{timeOrigin:123456},getComputedStyle:()=>({visibility:'visible'}),
    document:{forms:[form],visibilityState:'visible',querySelector:()=>null}};
  const run=()=>require('node:vm').runInNewContext(source,context);
  return {run,form,button,context,input,ids,count:()=>count};
}
for(const host of ['mooc1.chaoxing.com','www.icourse163.org','u.unipus.cn','uai.unipus.cn']){
  const a=fixture(host);
  const preview=a.run(null);
  assert.equal(preview.state,'preview');
  assert.equal(a.count(),0);
  assert.equal(a.run().snapshot,preview.snapshot);
  assert.equal(a.count(),0);
  for(const change of [
    f=>f.ids['data-user-id']='someone',f=>f.ids['data-course-id']='other',
    f=>f.ids['data-work-id']='b',f=>f.input.value='changed',
    f=>f.button.hasAttribute=()=>true,f=>f.form.action='https://other.invalid/work/send',
    f=>f.form.action=f.context.location.origin+'/exam/send',
    f=>f.form.action=f.context.location.origin+'/work/withdraw',
    f=>f.input.hasAttribute=()=>true,f=>f.input.wrap='hard',
    f=>f.form.elements.push(f.button),
    f=>f.context.performance.timeOrigin++,f=>f.input.type='file',
    f=>f.context.document.visibilityState='hidden',f=>f.context.window.top={}
  ]){
    const b=fixture(host), proof=b.run(null).snapshot;
    change(b);
    assert.notEqual(b.run().snapshot,proof);
    assert.equal(b.count(),0);
  }
}
assert.equal(fixture('unknown.invalid').run(null).state,'unsupported');
""",
        ],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      expect(result.exitCode, 0, reason: result.stderr.toString());
    },
  );
}
