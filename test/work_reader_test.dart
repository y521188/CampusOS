import 'dart:convert';
import 'dart:io';

import 'package:campusos/contracts/campus.dart';
import 'package:campusos/external/work_reader.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.campusos/portal');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('execute the bundled selectors on synthetic documents', () async {
    final result = await Process.run(
      'node',
      [
        '-e',
        r"""
const assert = require('node:assert/strict');
const js = require('node:fs').readFileSync('android/app/src/main/assets/work-page.js','utf8');
const read = (hostname,selector,title,status,frame=false,editing=false)=>{
  const node = innerText=>({innerText,getClientRects:()=>[1],getAttribute:()=>null});
  const row = {...node(''),get innerText(){throw Error('whole row read')},
    querySelector(q){
      if (q.includes(selector)) return null;
      if (editing && q.includes('textarea')) return node('answer');
      if (q.includes('.status')) return node(status);
      if (q.includes('.work-title')||q.includes('.test-title')) return node(title);
      if (q.includes('.course-name')) return node('课程');
      if (q.includes('.deadline')) return node('截止时间：2026-12-25 10:00');
      return null;
    }};
  const document={querySelectorAll:q=>q==='iframe'&&frame?[node('')]:q.includes(selector)?[row]:[]};
  return require('node:vm').runInNewContext(js,{location:{protocol:'https:',hostname},document,
    getComputedStyle:()=>({visibility:'visible'})});
};
for(const [host,selector] of [['mooc1.chaoxing.com','goTask'],['u.unipus.cn','.homework-item'],
  ['uai.unipus.cn','.assignment-item'],['www.icourse163.org','.m-TestList']]){
  const r=read(host,selector,'作业','未提交');
  assert.equal(r.state,'page');
  assert.equal(r.items[0].course,'课程');
  assert.equal(r.items[0].title,'作业');
  assert.equal(read(host,selector,'已完成时态辨析','未提交').state,'page');
  assert.equal(read(host,selector,'已提交人数：15','未提交').state,'page');
  assert.equal(r.items[0].due.join(','),'2026,12,25,10,0,0');
  assert.equal(read(host,selector,'作业','已提交').state,'unknown');
  assert.equal(read(host,selector,'作业','已截止 未提交').state,'unknown');
  assert.equal(read(host,selector,'作业','未提交',true).state,'partial');
  assert.equal(read(host,selector,'作业','未提交',false,true).state,'unknown');
  assert.equal(read(host,selector,'https://private.invalid','未提交').state,'unknown');
  for (const unsafe of ['姓名：某某','学号 20260123','答案：文字','\u202e标题'])
    assert.equal(read(host,selector,unsafe,'未提交').state,'unknown');
}
assert.equal(read('uai.unipus.cn','.task-item','姓名','进行中').state,'unknown');
assert.equal(read('www.icourse163.org','.m-TestList','作业','前往测验 有效提交次数 0/3').state,'page');
assert.equal(read('www.icourse163.org','.m-TestList','作业','前往测验 有效提交次数 1/3').state,'unknown');
assert.equal(read('sso.unipus.cn','goTask','','').state,'login');
assert.equal(read('not.example','goTask','作业','未提交').state,'unknown');
""",
      ],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    expect(result.exitCode, 0, reason: result.stderr.toString());
  });

  test('read one page, normalize time, preserve unknown status', () async {
    final reader = WorkReader();
    for (final campus in Campus.values) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments;
        expect(call.method, 'readPage');
        expect(args['campus'], campus.name);
        expect(args['domains'], contains(Uri.parse(args['url']).host));
        return jsonEncode({
          'state': 'page',
          'items': [
            {
              'title': '作业',
              'course': '一',
              'due': [2026, 12, 25, 10, 0, 0],
            },
            {
              'title': '作业',
              'course': '二',
              'due': [2026, 2, 30, 1, 0, 0],
            },
          ],
        });
      });
      final page = await reader.read(campus, uai: campus == Campus.unipus);
      expect(page.tasks.first.due, DateTime.utc(2026, 12, 25, 2));
      expect(page.tasks.last.due, isNull);
      expect(page.tasks.first.id, isNot(page.tasks.last.id));
    }
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => jsonEncode({
        'state': 'page',
        'items': [
          {'title': '作业', 'course': '学号 20260123', 'due': null},
        ],
      }),
    );
    expect((await reader.read(Campus.mooc)).state, PageState.unavailable);
    for (final state in ['login', 'unknown', 'page', 'malformed']) {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => jsonEncode({'state': state, 'items': []}),
      );
      final page = await reader.read(Campus.mooc);
      expect(page.state, switch (state) {
        'login' => PageState.login,
        'unknown' => PageState.unknown,
        _ => PageState.unavailable,
      });
    }
  });
}
