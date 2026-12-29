import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design.dart';
import 'glyph.dart';

class UpdateHost extends StatefulWidget {
  const UpdateHost({required this.child, super.key});
  final Widget child;

  @override
  State<UpdateHost> createState() => _UpdateHostState();
}

class _UpdateHostState extends State<UpdateHost> {
  static const channel = MethodChannel('org.campusos/updates');
  late final AppLifecycleListener lifecycle;
  String? announced;
  Map data = const {};
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? prompt;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: () => send('resume'));
    channel.setMethodCallHandler((call) async {
      if (call.method == 'state') receive(call.arguments as Map);
    });
    send('resume');
  }

  @override
  void dispose() {
    lifecycle.dispose();
    channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> send(String action, [Object? value]) async {
    try {
      final result = await channel.invokeMapMethod<String, Object?>(
        action,
        value ?? data['id'],
      );
      if (result != null) receive(result);
    } on MissingPluginException {
      // Older Android hosts do not advertise updates.
    } on PlatformException {
      if (mounted) receive({...data, 'message': 'unavailable'});
    }
  }

  void receive(Map next) {
    if (!mounted) return;
    setState(() => data = next);
    final id = next['id'];
    if (next['phase'] != 'ready' || announced != id) {
      prompt?.close();
      prompt = null;
    }
    if (id == null || id == announced || next['phase'] != 'ready') return;
    announced = id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || data['id'] != id || data['phase'] != 'ready') return;
      final shown = ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          showCloseIcon: true,
          persist: false,
          duration: const Duration(seconds: 8),
          content: Text('CampusOS ${data['version']} 已下载'),
          action: SnackBarAction(
            label: '安装',
            onPressed: () {
              if (mounted && data['id'] == id && data['phase'] == 'ready') {
                send('install', id);
              }
            },
          ),
        ),
      );
      prompt = shown;
      shown.closed.then((_) {
        if (prompt == shown) prompt = null;
      });
    });
  }

  @override
  Widget build(BuildContext context) =>
      _Updates(data: data, send: send, child: widget.child);
}

class _Updates extends InheritedWidget {
  const _Updates({
    required this.data,
    required this.send,
    required super.child,
  });
  final Map data;
  final Future<void> Function(String, [Object?]) send;
  static _Updates of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<_Updates>()!;
  @override
  bool updateShouldNotify(_Updates oldWidget) => oldWidget.data != data;

  String get current => data['current'] ?? '';
  String? get version => data['version'];
  String get phase => data['phase'] ?? 'idle';
  String get status => switch (phase) {
    'checking' => '正在检查更新…',
    'empty' => '暂无正式发布',
    'latest' => '已是最新版本',
    'available' => '发现新版本 $version',
    'downloading' => '正在下载 ${data['percent']}%',
    'failed' => '下载或校验失败',
    'verifying' => '正在校验安装包…',
    'ready' => '新版本 $version 已下载',
    _ => '检查更新',
  };
}

class AboutEntry extends StatelessWidget {
  const AboutEntry({super.key});

  @override
  Widget build(BuildContext context) {
    final updates = _Updates.of(context);
    if (updates.current.isEmpty) return const SizedBox.shrink();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Badge(
        isLabelVisible: updates.version != null,
        child: const Glyph(Icons.info_outline),
      ),
      title: const Text('关于'),
      trailing: const Glyph(Icons.chevron_right_rounded, size: 19),
      onTap: () => Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (_) => const _About()),
      ),
    );
  }
}

class _About extends StatelessWidget {
  const _About();

  @override
  Widget build(BuildContext c) {
    final updates = _Updates.of(c);
    final auto = updates.data['auto'] == true;
    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(pageInset),
          children: [
            const SizedBox(height: 32),
            Center(
              child: Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: accent(c),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Icon(
                  Icons.school_rounded,
                  size: 46,
                  color: Theme.of(c).colorScheme.onPrimary,
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'CampusOS',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              '版本 ${updates.current}',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted(c)),
            ),
            const SizedBox(height: 36),
            SurfacePanel(
              Column(
                children: [
                  ListTile(
                    title: const Text('软件更新'),
                    subtitle: Text(updates.status),
                    trailing: Badge(
                      isLabelVisible: updates.version != null,
                      child: const Glyph(Icons.chevron_right_rounded, size: 19),
                    ),
                    onTap: () {
                      if (updates.version == null) updates.send('check');
                      showModalBottomSheet<void>(
                        context: c,
                        isScrollControlled: true,
                        useSafeArea: true,
                        showDragHandle: true,
                        backgroundColor: paper(c),
                        builder: (_) => const _UpdateSheet(),
                      );
                    },
                  ),
                  Divider(
                    height: 1,
                    indent: pageInset,
                    endIndent: pageInset,
                    color: line(c),
                  ),
                  SwitchListTile(
                    title: const Text('自动下载更新'),
                    subtitle: const Text('仅在 Wi-Fi 下下载，安装前会询问你'),
                    value: auto,
                    onChanged: (value) => updates.send('auto', value),
                  ),
                ],
              ),
              radius: panelRadius,
            ),
          ],
        ),
      ),
    );
  }
}

class _UpdateSheet extends StatelessWidget {
  const _UpdateSheet();

  @override
  Widget build(BuildContext c) {
    final updates = _Updates.of(c);
    final data = updates.data;
    final version = updates.version;
    final phase = updates.phase;
    final message = switch (data['message']) {
      'checkFailed' => '检查失败，请检查网络或稍后重试。',
      'permission' => '允许安装此来源的应用后，请返回并再次点按安装。',
      'installFailed' => '无法打开系统安装器，请稍后重试。',
      'unavailable' => '更新服务暂不可用。',
      _ => null,
    };
    final busy = phase == 'checking' || phase == 'verifying';
    final (action, label) = switch (phase) {
      'ready' => ('install', '安装更新'),
      'downloading' => ('cancel', '取消下载'),
      'failed' => ('download', '重新下载'),
      'available' => ('download', '立即下载'),
      _ => ('check', '检查更新'),
    };
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              version == null ? '软件更新' : 'CampusOS $version',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              version == null
                  ? '当前版本 ${updates.current}'
                  : '当前版本 ${updates.current}  ·  ${(data['bytes'] / 1048576).toStringAsFixed(1)} MB',
              style: TextStyle(color: muted(c)),
            ),
            if (version != null &&
                (data['notes'] as String).trim().isNotEmpty) ...[
              const SizedBox(height: 24),
              const Text('更新内容', style: rowTitle),
              const SizedBox(height: 8),
              Text(data['notes'], style: const TextStyle(height: 1.6)),
            ],
            const SizedBox(height: 24),
            if (busy || phase == 'downloading') ...[
              LinearProgressIndicator(
                value: busy ? null : data['percent'] / 100,
              ),
              const SizedBox(height: 12),
            ],
            if (message != null || phase != 'idle')
              Text(
                message ?? updates.status,
                style: TextStyle(color: accent(c)),
              ),
            const SizedBox(height: 16),
            if (!busy)
              FilledButton(
                onPressed: () => updates.send(action),
                child: Text(label),
              ),
            if (version != null && !busy && phase != 'downloading')
              TextButton(
                onPressed: () => updates.send('check'),
                child: const Text('检查更新'),
              ),
          ],
        ),
      ),
    );
  }
}
