import 'package:campusos/services/agent_run.dart';
import 'package:campusos/services/manual_skill.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const skill =
      '---\nname: compare-price\ndescription: 比较报价\nallowed-tools: calculate ask\n---\n求总价 $placeholder';
  test('parses a flat subset without inheriting permissions', () {
    final s = ManualSkill.parse(skill.replaceAll('\n', '\r\n'));
    expect(s.name, 'compare-price');
    expect(s.description, '比较报价');
    expect(s.requested, {'calculate', 'ask'});
    expect(() => s.requested.add('search'), throwsUnsupportedError);
    expect(s.preview(r'12 $ARGUMENTS'), contains(r'"12 $ARGUMENTS"'));
    expect(() => s.preview(''), throwsFormatException);
    expect(() => s.preview('密码：测试'), throwsFormatException);
    expect(
      () => s.start('2', {'document': '文档'}, () => true),
      throwsFormatException,
    );
    expect(
      () => s.start('2', {'ask': '询问'}, () => false),
      throwsFormatException,
    );
    final plain = ManualSkill.parse(
      '---\nname: revise\ndescription: 改写\n---\n改成两句',
    );
    expect(plain.requested, isEmpty);
    expect(plain.preview('原文'), contains('用户输入 "原文"'));
    expect(
      () => plain.start('', {'calculate': '计算'}, () => true),
      throwsFormatException,
    );
  });
  test('rejects unsupported tools, duplicate fields and damaged skills', () {
    for (final bad in [
      '---\n---',
      skill.replaceFirst('---\n', ''),
      skill.replaceFirst('name:', 'name: other\nname:'),
      skill.replaceFirst('description:', 'on-load: run\ndescription:'),
      skill.replaceFirst('compare-price', '../item'),
      skill.replaceFirst('compare-price', 'a--b'),
      skill.replaceFirst('calculate ask', 'search'),
      skill.replaceFirst('calculate ask', 'Bash'),
      skill.replaceFirst('calculate ask', 'ask ask'),
      skill.replaceFirst('calculate ask', 'read_page'),
      '$skill\nhttps://example.org',
      skill + '文' * 1601,
    ]) {
      expect(() => ManualSkill.parse(bad), throwsFormatException);
    }
    final web = ManualSkill.parse(
      skill.replaceFirst('calculate ask', 'search read_page'),
    );
    expect(
      () => web.start('2', {'search': '搜索'}, () => true),
      throwsFormatException,
    );
    expect(
      () => ManualSkill.parse('$skill$placeholder').preview('数' * 1100),
      throwsFormatException,
    );
  });
  test(
    'a recipe uses normal tool approval and does not elevate rights',
    () async {
      var alive = true, approved = 0;
      final run = ManualSkill.parse(skill)
          .start('5+3', {'calculate': '计算'}, () => alive);
      expect(run.phase, RunPhase.ready);
      await run.plan((p) async {
        expect(p, contains('5+3'));
        return () async => 'USE ask\n额外信息';
      });
      expect(run.issue, RunIssue.malformed);
      await run.plan(
        (p) async =>
            () async => 'USE calculate\n5+3',
      );
      expect(run.phase, RunPhase.proposed);
      expect(run.results, isEmpty);
      await run.confirm(run.proposal!, () async {
        approved++;
        return '8';
      });
      expect(approved, 1);
      await run.plan((p) async {
        expect(p, contains('8'));
        return () async => 'DONE\n总价 8';
      });
      expect(run.answer, '总价 8');
      final other = ManualSkill.parse(skill)
          .start('5+3', {'calculate': '计算'}, () => alive);
      await other.plan(
        (p) async =>
            () async => 'USE calculate\n5+3',
      );
      alive = false;
      await other.confirm(other.proposal!, () async {
        approved++;
        return '8';
      });
      expect(approved, 1);
      expect(other.phase, RunPhase.stopped);
    },
  );
}

const placeholder = r'$ARGUMENTS';
