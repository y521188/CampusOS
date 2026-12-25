import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'images are rendered locally and tainted pixels are never extracted',
    () async {
      final r = await Process.run('node', [
        '-e',
        r"""
const vm=require('node:vm'),a=require('node:assert/strict');
const js=require('node:fs').readFileSync('android/app/src/main/assets/cx-image.js','utf8');
let hidden=false,taint=false;
const img={isConnected:true,getAttribute:()=>null,naturalHeight:1000,naturalWidth:2000,complete:true,closest:s=>s.startsWith('.mark_name'),getClientRects:()=>[1]};
const canvas={getContext:()=>({fillRect(){},drawImage(){}}),toDataURL(){if(taint)throw Error();return 'data:image/jpeg;base64,YWJj'}};
const win={},doc={hasFocus:()=>!hidden,visibilityState:'visible',querySelector(){},querySelectorAll:()=>[{querySelectorAll:()=>[img]}],createElement:()=>canvas};
const read=vm.runInNewContext(js,{window:win,top:win,document:doc,location:{origin:'https://mooc1.chaoxing.com',pathname:'/work'},getComputedStyle:()=>({visibility:'visible'})});
a.equal(read(1,0),'YWJj');a.equal(canvas.width,1080);a.equal(read(2,0),null);
img.parentElement={getAttribute:k=>k==='aria-hidden'?'true':null};a.equal(read(1,0),null);
img.parentElement=null;
hidden=true;a.equal(read(1,0),null);hidden=false;taint=true;a.equal(read(1,0),null);
""",
      ]);
      expect(r.exitCode, 0, reason: r.stderr.toString());
    },
  );
}
