import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design.dart';

class PhoneControl extends StatefulWidget {
  const PhoneControl({
    super.key,
    required this.provider,
    required this.model,
    required this.account,
    required this.draft,
    required this.current,
  });

  final String provider, model, draft;
  final String? account;
  final bool Function() current;

  @override
  State<PhoneControl> createState() => _PhoneControlState();
}

class _PhoneControlState extends State<PhoneControl>
    with WidgetsBindingObserver {
  static const phone = MethodChannel('org.campusos/phone');
  late final task = TextEditingController(text: widget.draft);
  final allowed = <String, String>{};
  String status = 'checking', message = '';
  bool sending = false, picking = false;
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
    task.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  Future<void> refresh() async {
    final id = ++sequence;
    String? value;
    try {
      value = await phone.invokeMethod<String>('status');
    } on Exception {
      value = null;
    }
    if (mounted && id == sequence) {
      setState(() => status = value ?? 'missing');
    }
  }

  Future<void> command(String name) async {
    try {
      if (await phone.invokeMethod<bool>(name) != true) throw StateError(name);
    } catch (_) {
      if (mounted) setState(() => message = '操作未完成，请检查无障碍服务。');
    }
    if (mounted) await refresh();
  }

  Future<void> choose() async {
    if (picking) return;
    setState(() => picking = true);
    try {
      final apps = await phone.invokeMapMethod<String, String>('apps');
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      if (apps == null || apps.isEmpty) {
        setState(() => message = '没有找到可选应用');
        return;
      }
      final selection = Map.of(allowed)
        ..removeWhere((id, name) => apps[id] != name);
      String query = '';
      final done = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (c) => StatefulBuilder(
          builder: (c, update) {
            final matches = apps.entries
                .where(
                  (e) => '${e.key} ${e.value}'.toLowerCase().contains(query),
                )
                .toList();
            return Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                0,
                16,
                MediaQuery.viewInsetsOf(c).bottom,
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '本次可访问 · ${selection.length}/5',
                            style: rowTitle,
                          ),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('完成'),
                        ),
                      ],
                    ),
                    TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: '搜索应用名称或包名',
                      ),
                      onChanged: (v) =>
                          update(() => query = v.trim().toLowerCase()),
                    ),
                    Expanded(
                      child: matches.isEmpty
                          ? const Center(child: Text('没有匹配的应用'))
                          : ListView.builder(
                              itemCount: matches.length,
                              itemBuilder: (c, i) {
                                final app = matches[i];
                                final checked = selection.containsKey(app.key);
                                return CheckboxListTile(
                                  title: Text(app.value),
                                  subtitle: Text(app.key),
                                  value: checked,
                                  onChanged: !checked && selection.length >= 5
                                      ? null
                                      : (value) => update(() {
                                          if (checked) {
                                            selection.remove(app.key);
                                          } else {
                                            selection[app.key] = app.value;
                                          }
                                        }),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
      if (mounted && done == true) {
        setState(() {
          allowed
            ..clear()
            ..addAll(selection);
          message = '';
        });
      }
    } catch (_) {
      if (mounted) setState(() => message = '无法获取应用列表');
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Future<void> start() async {
    if (sending ||
        picking ||
        status != 'ready' ||
        allowed.isEmpty ||
        task.text.trim().isEmpty ||
        task.text.length > 300 ||
        !widget.current()) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      sending = true;
      message = '';
    });
    String? result;
    try {
      result = await phone.invokeMethod<String>('start', {
        'provider': widget.provider,
        'model': widget.model,
        'account': widget.account,
        'apps': allowed.keys.toList(),
        'question': task.text.trim(),
      });
    } on Exception {
      result = null;
    }
    if (!mounted) return;
    setState(() {
      sending = false;
      message = switch (result) {
        'done' => '模型已结束任务，请核对应用中的结果。',
        'cancel' => '已取消本次授权',
        'stopped' => '任务已停止',
        'manual' => '需要你接管，请在原应用中继续。',
        'model' => '模型未返回可用动作，已停止。',
        _ => '未能继续，请核对任务、应用和无障碍状态。',
      };
    });
    await refresh();
  }

  @override
  Widget build(BuildContext context) {
    final ready = status == 'ready';
    final running = sending || status == 'busy';
    final accentColor = ready ? const Color(0xff158363) : accent(context);
    return Scaffold(
      appBar: AppBar(title: const Text('操作手机')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Material(
              color: accentColor.withValues(alpha: .09),
              borderRadius: BorderRadius.circular(20),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                leading: Icon(
                  ready ? Icons.check_circle_outline : Icons.touch_app_outlined,
                  color: accentColor,
                ),
                title: Text(switch (status) {
                  'ready' => '无障碍服务已连接',
                  'off' => '开启无障碍服务',
                  'busy' => '正在操作手机',
                  'checking' => '正在检查连接',
                  _ => '此版本暂不支持操作手机',
                }),
                subtitle: Text(
                  status == 'off' ? '在系统设置中选择 CampusOS 操作手机' : '仅在任务授权期间读取控件',
                ),
                trailing: status == 'off'
                    ? const Icon(Icons.chevron_right)
                    : null,
                onTap: status == 'off' && !running
                    ? () => command('setup')
                    : null,
              ),
            ),
            const SizedBox(height: 24),
            const Text('本次任务', style: rowTitle),
            const SizedBox(height: 12),
            TextField(
              controller: task,
              maxLength: 300,
              minLines: 2,
              maxLines: 5,
              enabled: !running,
              decoration: const InputDecoration(
                hintText: '例如，打开学习通，找到我的课程',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() => message = ''),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.apps_rounded),
              title: const Text('允许访问的应用'),
              subtitle: Text(
                allowed.isEmpty ? '请选择，最多 5 个' : allowed.values.join('、'),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: !ready || picking || running ? null : choose,
            ),
            const Divider(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.auto_awesome_outlined),
              title: Text(widget.model),
              subtitle: Text(widget.provider),
            ),
            Text(
              '确认后，任务文字、所选应用和筛选后的控件标签将发给该模型。普通导航会连续执行，填入文字前会请你核对。遇到敏感页面请接管，可随时在浮条上停止。',
              style: TextStyle(height: 1.55, color: muted(context)),
            ),
            const SizedBox(height: 20),
            if (message.isNotEmpty)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(message),
                ),
              ),
            if (running)
              OutlinedButton(
                onPressed: () => command('stop'),
                child: const Text('停止任务'),
              )
            else
              FilledButton(
                onPressed:
                    ready &&
                        !picking &&
                        allowed.isNotEmpty &&
                        task.text.trim().isNotEmpty &&
                        task.text.length <= 300
                    ? start
                    : null,
                child: const Text('核对并授权'),
              ),
          ],
        ),
      ),
    );
  }
}
