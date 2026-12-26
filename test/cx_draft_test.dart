import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'only compare manual choices, never trigger page save or submit',
    () async {
      final result = await Process.run('node', [
        '-e',
        r"""
const vm=require('node:vm'),a=require('node:assert/strict');
const source=require('node:fs').readFileSync('android/app/src/main/assets/cx-draft.js','utf8');
let saves=0,submits=0,role='checkbox',focus=true,hidden=false,completed=false;
const selected=new Set();
const make=l=>Object.freeze({isConnected:true,getClientRects:()=>[1],
 matches:s=>s==='div.answerBg'||selected.has(l),closest:()=>false,
 querySelector:s=>s.startsWith('.num')?{innerText:l}:null,getAttribute:k=>k==='role'?role:null,
 click(){saves++;submits++},dispatchEvent(){submits++}});
const opt=['A','B','C'].map(make);
const doc=Object.freeze({visibilityState:'visible',hasFocus:()=>focus,querySelector:()=>completed,
 querySelectorAll:()=>[{querySelectorAll:()=>opt}]});
const verify=vm.runInNewContext(source,{document:doc,getComputedStyle:()=>({visibility:hidden?'hidden':'visible'})});
const question={stem:'例',number:1,options:['甲','乙','丙'],kind:'多选题',media:false,writable:true,answered:false};
const sheet={kind:'sheet',title:'作业',questions:[question]};
const read=()=>({...sheet,questions:[{...question,answered:!!selected.size,writable:!selected.size}]});
const plan=[[1,'AC']];
const run=(x=plan,b=sheet)=>verify(read,b,x).state;
a.equal(run(),'blocked'); // A blank page must stay blank.
selected.add('A');a.equal(run(),'blocked');
selected.add('C');a.equal(run(),'verified');a.equal(verify(read,sheet,plan).count,1);
for(const bad of [[],[[1,'AA']],[[1,'D']],[[1,'a']],[[1,'A'],[1,'C']],[[1,'CA']],[[2,'A']]])a.equal(run(bad),'blocked');
for(const diff of [{answered:true},{media:true},{writable:false},{formula:'x'},{stem:'其他'},
 {options:['丙','乙','甲']},{number:2},{kind:'单选题'}]){
  a.equal(run(plan,{...sheet,questions:[{...question,...diff}]}),'blocked');
}
a.equal(run(plan,{...sheet,title:'其他'}),'blocked');
a.equal(run(plan,{...sheet,partial:true}),'blocked');
role='radio';a.equal(run(),'blocked');role='checkbox';
hidden=true;a.equal(run(),'blocked');hidden=false;
completed=true;a.equal(run(),'blocked');completed=false;
focus=false;a.equal(run(),'blocked');focus=true;
// The other question was answered before reading. A different selection
// keeps its answered flag true. No existing answer is available to compare.
const twoRows={...doc,querySelectorAll:()=>[...doc.querySelectorAll(),{querySelectorAll:()=>opt}]};
const compare=vm.runInNewContext(source,{document:twoRows,getComputedStyle:()=>({visibility:'visible'})});
const two=(first,answered)=>({...sheet,questions:[first,{...question,number:2,answered,writable:!answered}]});
for(const before of [true,false])for(const after of [true,false]){
  const result=compare(()=>two(read().questions[0],after),two(question,before),plan);
  a.equal(result.state,before||after?'blocked':'verified');
}
selected.add('B');a.equal(run(),'blocked');
a.equal(saves,0);a.equal(submits,0);
""",
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
    },
  );
}
