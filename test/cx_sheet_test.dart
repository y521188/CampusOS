import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'extracts a sheet without IDs, answers, images or links, blocks timers',
    () async {
      final r = await Process.run('node', [
        '-e',
        r"""
const a=require('node:assert/strict'),vm=require('node:vm');
const js=require('node:fs').readFileSync('android/app/src/main/assets/cx-sheet.js','utf8');
const read=(o={})=>{
 const node=innerText=>({innerText,isConnected:true,getClientRects:()=>[1],getAttribute:()=>null,closest:()=>null,
   matches:()=>false,querySelector:()=>null,querySelectorAll:()=>[]});
 const stem={...node(o.stem||'1. 单选题 示例'),querySelectorAll:()=>o.hidden?[{...node('secret'),hidden:true}]:[]};
 const items=['A','B'].map(l=>({...node(''),matches:s=>s==='div.answerBg'||o.done&&s.startsWith('.checked'),
  getAttribute:()=> 'radio',querySelector:s=>s.startsWith('.checked')?null:node(s.includes('num_option')?l:'内容'+l)}));
 const row={...node(''),matches:q=>q==='.questionLi',querySelector:q=>q.startsWith('.mark_name')?stem:null,
   querySelectorAll:q=>q.startsWith('[role=radio')?items:o.img&&q.includes('img')?[{...node(''),closest:s=>s.includes('.stem')?row:null,getAttribute:k=>k==='alt'?'x²':null}]:[]};
 const document={visibilityState:'visible',title:'作业',body:node(''),
 querySelector:q=>q.startsWith('.work-title')?node('第1次作业'):q.includes('password')&&o.timer?{}:null,
 querySelectorAll:()=>[row]};
 const window={};
 return vm.runInNewContext(js,{window,top:window,location:{pathname:'/mooc-ans/work/doHomeWorkNew',origin:o.origin||'https://mooc1.chaoxing.com'},document,
 getComputedStyle:()=>({visibility:'visible'})});
};
a.equal(read().questions[0].writable,true);
a.equal(read({done:true}).questions[0].writable,false);
a.equal(read({img:true}).questions[0].formula,'x²');
a.equal(read({img:true}).questions[0].writable,false);
for(const o of [{hidden:true},{timer:true},{origin:'http://mooc1.chaoxing.com'},{stem:'学号 123'}])a.equal(read(o),null);
""",
      ]);
      expect(r.exitCode, 0, reason: r.stderr.toString());
    },
  );
}
