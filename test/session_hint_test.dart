import 'dart:io';

import 'package:campusos/bootstrap.dart';
import 'package:campusos/contracts/campus.dart';
import 'package:campusos/external/portal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'platform visits share neither a domain list nor an authentication proof',
    () async {
      const channel = MethodChannel('org.campusos/portal');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final accounts = androidAccounts();
      final domains = <String>{};
      for (final campus in Campus.values) {
        for (final host in PlatformPortal.domains(campus)) {
          expect(domains.add(host), isTrue);
        }
        for (final entry in {
          'signIn': SessionHint.signIn,
          'observed': SessionHint.observed,
          'closed': SessionHint.unknown,
          'unexpected': SessionHint.unavailable,
        }.entries) {
          messenger.setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'open');
            expect(call.arguments['campus'], campus.name);
            expect(
              PlatformPortal.allows(campus, Uri.parse(call.arguments['url'])),
              isTrue,
            );
            return entry.key;
          });
          expect(await accounts.open(campus), entry.value);
        }
      }
      for (final host in [
        'i.chaoxing.com',
        'mooc2-ans.chaoxing.com',
        'mooc1-1.chaoxing.com',
      ]) {
        expect(PlatformPortal.allows(Campus.chaoxing, Uri.https(host)), isTrue);
        expect(
          PlatformPortal.allows(
            Campus.chaoxing,
            Uri.https('$host.example.org'),
          ),
          isFalse,
        );
        expect(PlatformPortal.allows(Campus.mooc, Uri.https(host)), isFalse);
      }
    },
  );

  test('only fixed hints leave the page, login and hidden content override stale identity', () async {
    final r = await Process.run('node', [
      '-e',
      r"""
const assert = require('node:assert/strict');
const js = require('node:fs').readFileSync('android/app/src/main/assets/session-hint.js','utf8');
function read(hostname, labels, selectors, hidden=false, overrides={}) {
 const el = str => ({innerText:str,hidden,getClientRects:()=>[1],getAttribute:()=>null,
   get value(){throw Error('unexpected input access')}});
 const document={querySelectorAll:s=>s.startsWith('a,button')?labels.map(el):
    selectors.some(x=>s.includes(x))?[el('private')]:[],
    get cookie(){throw Error('unexpected cookie access')}};
 const location={hostname,protocol:'https:',pathname:'/space/index',...overrides};
 const getComputedStyle=()=>({visibility:'visible',opacity:'1'});
 return eval(js);
}
for(const host of ['i.mooc.chaoxing.com','u.unipus.cn','www.icourse163.org']){
 assert.equal(read(host,[],[]),'unknown');
 assert.equal(read(host,['退出登录'],[]),'observed');
 assert.equal(read(host,['退出登录'],[],true),'unknown');
 assert.equal(read(host,['退出登录','登录'],[]),'signIn');
 assert.equal(read(host,['退出登录'],['input[type=password]']),'signIn');
 assert.equal(read(host,['我的课程'],[]),'unknown');
}
assert.equal(read('u.unipus.cn',[],['#SignIn']),'signIn');
assert.equal(read('u.unipus.cn',[],['#SignIn'],true),'unknown');
assert.equal(read('www.icourse163.org',[],['#SignIn']),'unknown');
assert.equal(read('u.unipus.cn',['我的班级'],['.user-info']),'observed');
assert.equal(read('www.icourse163.org',['我的学习'],['.avatar']),'observed');
assert.equal(read('i.mooc.chaoxing.com',['课程'],['iframe']),'observed');
assert.equal(read('www.icourse163.org.other',['退出登录'],[]),'unknown');
assert.equal(read('www.icourse163.org.other',['登录'],[]),'unknown');
assert.equal(read('u.unipus.cn',['登录'],[],false,{port:'8080'}),'unknown');
assert.equal(read('i.chaoxing.com',['退出登录'],[],false,{protocol:'http:'}),'unknown');
assert.equal(read('i.mooc.chaoxing.com',['课程'],['iframe'],false,{pathname:'/space/index-old'}),'unknown');
""",
    ]);
    expect(r.exitCode, 0, reason: r.stderr.toString());
  });
}
