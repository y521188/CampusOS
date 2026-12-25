import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'only approved blank answers, one action and fresh read per step',
    () async {
      final result = await Process.run('node', [
        '-e',
        r"""
const vm=require('node:vm'),a=require('node:assert/strict');
const source=require('node:fs').readFileSync('android/app/src/main/assets/cx-draft.js','utf8');
let clicks=0,blocked=false,role='checkbox',focus=true;
const make=l=>({l,isConnected:true,getClientRects:()=>[1],matches(s){return s==='div.answerBg'||!!this.on},
 closest:()=>false,querySelector:s=>s.startsWith('.num')?{innerText:l}:null,hasAttribute:()=>false,
 getAttribute:k=>k==='role'?role:blocked?'submitWork()':'selectItem()',click(){clicks++;this.on=true}});
const opt=['A','B','C'].map(make);
const doc={visibilityState:'visible',hasFocus:()=>focus,querySelectorAll:()=>[{querySelectorAll:()=>opt}]};
const step=vm.runInNewContext(source,{window:{addEventListener(){},removeEventListener(){}},document:doc,getComputedStyle:()=>({})});
const question={stem:'例',number:1,options:['甲','乙','丙'],kind:'多选题',media:false,writable:true,answered:false};
const sheet={kind:'sheet',title:'作业',questions:[question]};
const read=()=>({...sheet,questions:[{...question,answered:opt.some(b=>!!b.on),writable:!opt.some(b=>b.on)}]});
const run=(x,i=0,check=false,b=sheet)=>step(read,b,x,i,check).state;
const plan=[[1,'AC']];
for(const bad of [[],[[1,'AA']],[[1,'D']],[[1,'a']],[[1,'A'],[1,'C']],[[1,'CA']],[[2,'A']]])a.equal(run(bad),'blocked');
a.equal(run(plan,0,false,{...sheet,title:'其他'}),'blocked');
blocked=true;a.equal(run(plan),'blocked');blocked=false;
focus=false;a.equal(run(plan),'blocked');focus=true;
a.equal(run(plan,1),'blocked');a.equal(clicks,0);
a.equal(run(plan),'next');a.equal(run(plan),'blocked');
a.equal(run(plan,1),'next');a.equal(run(plan,2,true),'verified');a.equal(clicks,2);
opt[1].on=true;a.equal(run(plan,2,true),'blocked');a.equal(clicks,2);
""",
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
    },
  );
}
