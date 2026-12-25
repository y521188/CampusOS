import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'model_chat.dart';

/// Navigation proposals use fixed text. No work title, question, model
/// response or web page data may select an app or change the task.
Future<void> cxNavigate(BuildContext c) => Navigator.push<void>(
  c,
  MaterialPageRoute(builder: (_) => const _Navigation()),
);

class _Navigation extends StatefulWidget {
  const _Navigation();
  @override
  State<_Navigation> createState() => _NavigationState();
}

class _NavigationState extends State<_Navigation> with WidgetsBindingObserver {
  static const phone = MethodChannel('org.campusos/phone');
  static const app = 'com.chaoxing.mobile';
  static const destinations = ['我的课程', '作业', '待办'];
  String destination = destinations.first;
  String status = 'checking', message = '';
  bool waiting = false, stopping = false;
  int sequence = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    sequence++;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      refresh();
    } else {
      sequence++;
    }
  }

  Future<void> refresh() async {
    final id = ++sequence;
    String? state;
    try {
      state = await phone.invokeMethod<String>('status');
    } on Exception {
      state = null;
    }
    if (mounted && sequence == id) setState(() => status = state ?? 'missing');
  }

  Future<void> command(String method) async {
    if (stopping) return;
    if (method == 'stop') {
      // A pending app lookup must never authorize a launch after Stop,
      // even when its response arrives before the native stop acknowledgement.
      sequence++;
      setState(() => stopping = true);
    }
    try {
      if (await phone.invokeMethod<bool>(method) != true) {
        throw const FormatException();
      }
    } catch (_) {
      if (mounted) setState(() => message = '操作未完成，请返回手机任务页检查。');
    }
    if (mounted) await refresh();
    if (mounted && method == 'stop') setState(() => stopping = false);
  }

  Future<void> start() async {
    if (waiting ||
        stopping ||
        status != 'ready' ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    final session = ModelScope.of(context);
    if (session == null) {
      setState(() => message = '模型服务不可用。');
      return;
    }
    if (session.selected == null) {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (_) => ModelSettings(session)),
      );
    }
    final model = session.selected;
    if (model == null ||
        !mounted ||
        ModalRoute.isCurrentOf(context) != true ||
        waiting ||
        stopping ||
        status != 'ready') {
      return;
    }
    final id = sequence;
    setState(() {
      waiting = true;
      message = '';
    });
    try {
      final apps = await phone.invokeMapMethod<String, String>('apps');
      if (!mounted ||
          sequence != id ||
          ModalRoute.isCurrentOf(context) != true ||
          ModelScope.of(context) != session ||
          session.selected != model) {
        return;
      }
      if (apps?[app] == null) {
        message = '未找到可用的学习通 App，请返回助手使用原网页。';
        return;
      }
      final result = await phone.invokeMethod<String>('start', {
        'provider': model.provider,
        'model': model.model,
        'account': model.account,
        'apps': [app],
        'question': '打开学习通，找到「$destination」页面后停止。仅导航，不输入任何文字。',
      });
      if (!mounted) return;
      message = switch (result) {
        'cancel' => '已取消授权。',
        'manual' => '需要你接管，请在学习通中继续。',
        'stopped' => '任务已停止。',
        'done' => '任务结束，请检查学习通中的页面。',
        _ => '未能继续，请在原应用中查看。',
      };
    } on Exception {
      message = '导航暂不可用，请返回原网页。';
    } finally {
      if (mounted) {
        setState(() => waiting = false);
        await refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('手机导航')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.phone_android_rounded),
            title: const Text('学习通 App'),
            subtitle: Text(switch (status) {
              'checking' => '检查服务中…',
              'ready' => '无障碍服务已连接',
              'off' => '请在系统设置中手动开启无障碍服务',
              'busy' => '手机任务进行中',
              _ => '此版本暂未连接手机服务，可返回助手使用网页。',
            }),
          ),
          const SizedBox(height: 12),
          const Text('选择要查找的页面。仅授权学习通，任务需再次确认。遇到登录、考试或提交页面会停止，交由你接管。'),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            children: [
              for (final label in destinations)
                ChoiceChip(
                  label: Text(label),
                  selected: label == destination,
                  onSelected: waiting || stopping
                      ? null
                      : (_) => setState(() => destination = label),
                ),
            ],
          ),
          const SizedBox(height: 20),
          if (status == 'off')
            FilledButton(
              onPressed: () => command('setup'),
              child: const Text('打开无障碍设置'),
            )
          else if (status == 'busy' || waiting)
            OutlinedButton(
              onPressed: stopping ? null : () => command('stop'),
              child: const Text('停止手机任务'),
            )
          else
            FilledButton(
              onPressed: status == 'ready' && !stopping ? start : null,
              child: const Text('核对应用与授权'),
            ),
          if (message.isNotEmpty) Text(message),
          TextButton(
            onPressed: waiting || stopping ? null : refresh,
            child: const Text('重新检查'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('返回学习通助手'),
          ),
        ],
      ),
    ),
  );
}
