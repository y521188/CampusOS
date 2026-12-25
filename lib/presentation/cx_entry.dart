import 'package:flutter/material.dart';

import 'cx_navigation.dart';
import 'cx_paper.dart';
import 'cx_shelf.dart';
import 'work_list.dart';

bool looksLikeCxQuery(String input) =>
    input.length <= 300 &&
    input.contains('学习通') &&
    RegExp('作业|课程|待办|截止|题目').hasMatch(input);

Future<bool?> chooseCx(BuildContext c) => showModalBottomSheet<bool>(
  context: c,
  showDragHandle: true,
  useSafeArea: true,
  builder: (context) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.school_outlined),
          title: const Text('在学习通助手中查看'),
          subtitle: const Text('在本机筛选课程与日期，打开网页前由你选择读取范围'),
          onTap: () => Navigator.pop(context, true),
        ),
        ListTile(
          leading: const Icon(Icons.chat_outlined),
          title: const Text('继续作为普通问题发送'),
          subtitle: const Text('仅进入原有的模型核对流程'),
          onTap: () => Navigator.pop(context, false),
        ),
      ],
    ),
  ),
);

Future<void> openCx(BuildContext c, {String query = ''}) async {
  if (ModalRoute.isCurrentOf(c) != true) return;
  final inbox = WorkScope.of(c);
  if (inbox?.busy == true) return;
  FocusScope.of(c).unfocus();
  inbox?.clear();
  await Navigator.push<void>(
    c,
    MaterialPageRoute(
      builder: (_) => CxShelf(
        query: looksLikeCxQuery(query) ? query : '',
        navigate: cxNavigate,
        openSheet: (context, title) => Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => CxPaper(expected: title)),
        ),
      ),
    ),
  );
}
