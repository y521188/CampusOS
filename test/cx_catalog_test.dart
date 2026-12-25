import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'only visible pending labels on allowed pages and same-origin frames',
    () async {
      final r = await Process.run('node', [
        '-e',
        r"""
const vm=require('node:vm'), a=require('node:assert/strict');
const js=require('node:fs').readFileSync('android/app/src/main/assets/cx-catalog.js','utf8');
function run({origin='https://mooc1.chaoxing.com',path='/work',password=false,frame=false,unknown=false,privateLabel=false}={}){
 const doc={location:{origin,pathname:path},defaultView:{getComputedStyle:()=>({visibility:'visible'})},
   querySelector:q=>password&&q.includes('password')?{}:null};
 const label=innerText=>({innerText,querySelectorAll:()=>innerText==='内部'? [{ownerDocument:doc,hidden:true,getClientRects:()=>[1]}]:[],ownerDocument:doc,getClientRects:()=>[1],getAttribute:()=>null,closest:()=>null});
 const privateField={...label('不应读取的内容'),closest:q=>q.includes('.student-name')?{}:null,
    get innerText(){throw Error('private label must not be read')}};
 const row=(title,state,c)=>({...label(''),get innerText(){throw Error('no whole row')},querySelector(q){
   if(q.startsWith('.status'))return label(state);
   if(q.startsWith('.work-title'))return label(title);
   if(q.startsWith('.course-name'))return label(c);
   if(q.startsWith('.deadline'))return label('截止时间：2026年12月25日 15:08');
 }});
 doc.querySelectorAll=q=>privateLabel?(q.startsWith('.course-list')?[privateField]:[]):q.startsWith('li[')?unknown?[row('未识别','未知','课程')]:[row('内部','待做','课程'),row('第一章','待完成','数学'),row('第二章','已交','数学'),
 row('第三章','未提交','英语'),row('姓名 123456789','未交','数学'),row('无状态','','英语'),
 Object.assign(row('不可见','待做','英语'),{hidden:true})]:q==='iframe'?(frame?[{...label(''),contentDocument:null}]:[]) :unknown?[]:[label('语言学')];
 return JSON.parse(JSON.stringify(vm.runInNewContext(js,{document:doc,location:doc.location})));
}
a.deepEqual(run({privateLabel:true}),{kind:'catalog',courses:[],tasks:[],partial:true});
a.deepEqual(run({unknown:true}),{kind:'catalog',courses:[],tasks:[],partial:true});
const d=run({frame:true});
a.deepEqual(d.courses,['语言学','数学','英语']);
a.equal(d.partial,true);a.equal(d.tasks.length,2);
a.deepEqual(d.tasks[0],{title:'第一章',course:'数学',due:[2026,12,25,15,8,0]});
for(const x of [{origin:'https://mooc1.chaoxing.com.example'},{path:'/exam'},{password:true}])a.equal(run(x),null);
""",
      ]);
      expect(r.exitCode, 0, reason: r.stderr.toString());
    },
  );
}
