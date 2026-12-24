import '../contracts/campus.dart';

final class DemoTasks implements TaskSource {
  DemoTasks(this.now);
  final DateTime Function() now;
  @override
  bool get demo => true;

  @override
  Future<List<StudyTask>> list() async {
    final time = now().toUtc();
    return [
      (
        id: 'lab',
        campus: Campus.chaoxing,
        title: '实验报告',
        course: '图像处理',
        due: null,
      ),
      (
        id: 'read',
        campus: Campus.unipus,
        title: '阅读练习',
        course: '大学英语',
        due: time.add(const Duration(days: 1)),
      ),
      (
        id: 'scope',
        campus: Campus.mooc,
        title: '范围管理',
        course: '项目管理',
        due: time.add(const Duration(hours: 2)),
      ),
    ];
  }
}
