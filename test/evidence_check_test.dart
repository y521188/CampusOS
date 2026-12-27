import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:campusos/services/evidence_check.dart';

void main() {
  const sources = [
    (label: '资料一', text: '总价 142 元，售后期限为 30 天。'),
    (label: '资料二', text: '扣减 100 元。差价为 42 元。'),
  ];
  test('local pass lists unmatched numbers and direct quotes', () {
    final check = EvidenceCheck('核对报价', '总价 42 元。“支持换货”。保修 31 天。', sources);
    expect(check.claims, hasLength(3));
    expect(check.gaps, ['支持换货', '31']);
    expect(check.prompt(), contains('资料一'));
    expect(check.truncated, isFalse);
    for (final text in ['142', '42.1', '-42', '42%']) {
      final item = EvidenceCheck('查看', '42 元', [(label: '原文', text: text)]);
      expect(item.gaps, ['42']);
    }
  });

  test('grounded status requires an exact quote in the matching source', () {
    final check = EvidenceCheck('核对报价', '总价 142 元。售后 31 天。是否换货？', sources);
    final result = check.read(
      jsonEncode([
        [1, 'agree', 1, '总价 142 元', '价格一致'],
        [2, 'conflict', 1, '售后期限为 30 天', '期限不一致'],
        [3, 'unknown', 0, '', '原文未提及'],
      ]),
    );
    expect(result.map((r) => r.match), [
      SourceMatch.agrees,
      SourceMatch.conflicts,
      SourceMatch.unknown,
    ]);
    expect(result[1].quote, '售后期限为 30 天');
    expect(result[1].source, 1);
    expect(result[2].quote, isNull);
    expect(() => result.clear(), throwsUnsupportedError);
  });

  test(
    'unsupported positives and unanchored contradictions remain unknown',
    () {
      final check = EvidenceCheck('核对', '差价 42 元。', sources);
      for (final row in [
        [1, 'agree', 1, '总价 142 元', '一致'],
        [1, 'agree', 1, '42 元', '是'],
        [1, 'agree', 2, '扣减 100 元', '是'],
        [1, 'agree', 0, '材料', '是'],
        [1, 'conflict', 2, '资料一', '否'],
        [1, 'conflict', 12, '扣减 100 元', '否'],
      ]) {
        expect(check.read(jsonEncode([row])).single.match, SourceMatch.unknown);
      }
      final plain = EvidenceCheck('问题', '差价 42 元。', []);
      expect(
        plain.read('[[1,"agree",1,"差价 42 元","一致"]]').single.match,
        SourceMatch.unknown,
      );
    },
  );

  CheckedClaim compare(String claim, String source, String quote) {
    final check = EvidenceCheck('核对', claim, [(label: '原文', text: source)]);
    return check
        .read(
          jsonEncode([
            [1, 'agree', 1, quote, '核对原文'],
          ]),
        )
        .single;
  }

  test('another occurrence cannot justify a clipped number', () {
    for (final raw in ['142', '-42', '−42', '42%', '42.5', '42e2']) {
      final result = compare('总额 42', '总额 $raw，差价 42', '42');
      expect(result.match, SourceMatch.unknown, reason: raw);
      expect(result.source, isNull);
    }
    expect(
      compare('总额 42 元', '总额 142 元，差价 42 元', '42 元').match,
      SourceMatch.unknown,
    );
    expect(
      compare('差价 42 元', '总额 142 元，差价 42 元', '差价 42 元').match,
      SourceMatch.agrees,
    );
    expect(
      compare('费用 42', '费用 42.75 元，差价 42', '费用 42').match,
      SourceMatch.unknown,
    );
  });

  test('long and punctuated quotations need the entire cited passage', () {
    final long = '甲' * 121;
    for (final claim in ['“$long”', '"$long"', '「甲。乙」', '“乙”', '“未闭合']) {
      expect(compare(claim, '无关原文', '无关原文').match, SourceMatch.unknown);
    }
    expect(compare('“$long”', long, long).match, SourceMatch.agrees);
    expect(compare('“甲。乙”', '甲。乙', '甲。乙').match, SourceMatch.agrees);
  });

  test('unpaired marks cannot substantiate a claim in either direction', () {
    for (final mark in ['"', "'", '“', '”', '‘', '’', '「', '」', '『', '』']) {
      for (final claim in ['$mark未闭合', '未闭合$mark']) {
        final check = EvidenceCheck('核对', claim, sources);
        for (final verdict in ['agree', 'conflict']) {
          final item = check.read('[[1,"$verdict",1,"总价","核对"]]');
          expect(item.single.match, SourceMatch.unknown, reason: claim);
          expect(item.single.source, isNull);
          expect(item.single.quote, isNull);
        }
      }
    }
  });

  test('single quotes preserve punctuation and internal apostrophes', () {
    for (final text in ["don't. stop", 'don’t. stop', '甲。乙']) {
      expect(compare("'$text'", text, text).match, SourceMatch.agrees);
      expect(compare("'$text'", '其他', '其他').match, SourceMatch.unknown);
    }
    expect(compare("it's ok", "it's ok", "it's ok").match, SourceMatch.agrees);
  });

  test('truncation cannot turn partial facts into agreement', () {
    final answer = '资料记录“${'长' * 350}”';
    expect(compare(answer, '资料记录', '资料记录').match, SourceMatch.unknown);
    final text = '${'文' * 2998}421 元';
    final check = EvidenceCheck('核对', '42', [(label: '原文', text: text)]);
    expect(check.truncated, isTrue);
    expect(check.gaps, ['42']);
    expect(compare('42', text, '42').match, SourceMatch.unknown);
  });

  test('fails closed on malformed, duplicated and omitted claims', () {
    final check = EvidenceCheck('核对', '甲。乙。', sources);
    const ok = '[1,"agree",1,"总价","一致"]';
    for (final reply in [
      '',
      '{}',
      'no',
      '[]',
      '[$ok]',
      '[$ok,$ok]',
      '[$ok,{}]',
      '[$ok,[2,"pass",1,"总价","通过"]]',
      '[$ok,[2,"agree",1,"总价",""]]',
      '[$ok,[2,"unknown",0,"","理由"],{}]',
    ]) {
      expect(() => check.read(reply), throwsFormatException);
    }
  });

  test('full inputs are screened before bounded Unicode excerpts', () {
    expect(
      () => EvidenceCheck('任务', '内容', [
        (label: '资料', text: '${'文' * 3001}密码：示例'),
      ]),
      throwsFormatException,
    );
    expect(
      () => EvidenceCheck('问题', '答复', [
        ...sources,
        ...sources,
        ...sources,
        ...sources,
      ]),
      throwsFormatException,
    );
    final check = EvidenceCheck('文' * 801, '示例。' * 10, [
      (label: '资料', text: '${'文' * 2999}🌏'),
    ]);
    expect(check.truncated, isTrue);
    expect(check.claims, hasLength(8));
    expect(check.prompt(), contains('材料有截取'));
    expect(check.sources.single.text.length, 2999);
    expect(check.prompt().length, lessThanOrEqualTo(8000));
    expect(() => check.sources.clear(), throwsUnsupportedError);
  });
}
