import '../contracts/campus.dart';

/// No model or transport. Never echo prompts or infer authorization.
final class DemoTutor implements Tutor {
  @override
  Stream<String> reply(
    String prompt,
    Intent intent,
    List<StudyTask> tasks,
  ) async* {
    yield '[演示] ';
    yield switch (intent) {
      Intent.deadlines =>
        tasks.isEmpty
            ? '没有示例任务'
            : tasks.length > 1
            ? tasks.first.title
            : switch (tasks.single.id) {
                'scope' => '范围管理：先写出项目要交付什么，再列出明确不包含的工作。试着用一句话描述你的项目目标。',
                'read' => '阅读练习：先圈出题干中的关键词，再找原文里意思相同的表达。哪一句能支持你的选择？',
                'lab' => '实验报告：按目的、方法、结果和分析整理材料。先想一想，实验中改变了哪个变量？',
                _ => '请先读一遍题目，找出要求。',
              },
      Intent.accounts => '请从平台管理连接账号',
      Intent.help => '这里是本地演示。点一项待办再发送问题，就能查看该任务的示例讲解。',
    };
  }
}
