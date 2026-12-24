import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'offline confirmation binds the document, user, assignment and exact text',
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
  const run=value=>require('node:vm').runInNewContext(source+'\n('+JSON.stringify(value)+','+JSON.stringify(location.origin+'/work/send')+')',context);
  return {run,form,button,context,input,ids,count:()=>count};
}
for(const host of ['mooc1.chaoxing.com','www.icourse163.org','u.unipus.cn','uai.unipus.cn']){
  const a=fixture(host);
  const preview=a.run(null);
  assert.equal(preview.state,'preview');
  assert.equal(a.count(),0);
  assert.equal(a.run(preview.snapshot).state,'requested');
  assert.equal(a.count(),1);
  for(const change of [
    f=>f.ids['data-user-id']='someone',f=>f.ids['data-course-id']='other',
    f=>f.ids['data-work-id']='b',f=>f.input.value='changed',
    f=>f.button.hasAttribute=()=>true,f=>f.form.action='https://other.invalid/work/send',
    f=>f.form.action=f.context.location.origin+'/exam/send',
    f=>f.form.action=f.context.location.origin+'/work/withdraw',
    f=>f.input.hasAttribute=()=>true,f=>f.input.wrap='hard',
    f=>f.form.elements.push(f.button),f=>f.form.checkValidity=()=>false,
    f=>f.context.performance.timeOrigin++,f=>f.input.type='file',
    f=>f.context.document.visibilityState='hidden',f=>f.context.window.top={}
  ]){
    const b=fixture(host), proof=b.run(null).snapshot;
    change(b);
    assert.equal(b.run(proof).state,'unsupported');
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
