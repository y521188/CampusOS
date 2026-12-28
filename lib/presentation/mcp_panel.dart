import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/agent_run.dart';
import '../services/mcp_session.dart';
import 'agent_card.dart';
import 'design.dart';

/// A connection lives only on this page. Never bind remote tools to ordinary
/// chats, saved profiles, background jobs, or other tool proposals.
class McpPanel extends StatefulWidget {
  const McpPanel({super.key, required this.current, required this.prepare});
  final bool Function() current;
  final Future<ModelOperation?> Function(String) prepare;
  @override
  State<McpPanel> createState() => _McpPanelState();
}

class _McpPanelState extends State<McpPanel> with WidgetsBindingObserver {
  static const channel = MethodChannel('org.campusos/mcp');
  final address = TextEditingController(), input = TextEditingController();
  McpSession? client;
  McpTool? tool;
  AgentRun? run;
  bool busy = false, manual = false;
  String? message, result;
  bool get active => mounted && widget.current();
  bool get here => active && ModalRoute.isCurrentOf(context) == true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (mounted &&
        (state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached)) {
      reset('应用退到后台，连接已关闭。已发出的操作可能仍会完成。');
    }
  }

  void reset([String? text]) {
    client?.close();
    run?.stop();
    setState(() {
      client = null;
      tool = null;
      run = null;
      busy = false;
      result = null;
      input.clear();
      message = text;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    client?.close();
    run?.stop();
    input.dispose();
    address.dispose();
    super.dispose();
  }

  Future<void> connect() async {
    if (!here || busy || client != null) return;
    final url = address.text.trim();
    final c = McpSession(
      (method, args) => channel.invokeMethod<Object>(method, args),
      () => active,
    );
    setState(() {
      busy = true;
      message = null;
      client = c;
    });
    try {
      final ok = await c.connect(url);
      if (!mounted || client != c) return;
      if (!here || !ok) {
        reset('连接已取消。');
        return;
      }
      setState(() => busy = false);
    } catch (_) {
      if (mounted && client == c) {
        reset('未能连接。请检查公网 HTTPS 地址和 MCP 服务是否支持免登录连接。');
      }
    }
  }

  void choose(McpTool t) {
    if (!here || busy) return;
    setState(() {
      input.clear();
      message = null;
      result = null;
      tool = t;
      manual = false;
      run = null;
    });
  }

  Future<void> invoke() async {
    final c = client!, t = tool!;
    if (!here || busy || run != null || !c.active) return;
    setState(() {
      message = null;
      result = null;
    });
    try {
      if (!manual) {
        final owner = t.task(
          input.text,
          () => active && client == c && c.active && tool == t,
        );
        setState(() => run = owner);
        return;
      }
      setState(() => busy = true);
      final value = await c.call(t, input.text);
      if (!mounted || client != c || tool != t) return;
      if (!here) {
        reset();
        return;
      }
      setState(() {
        busy = false;
        result = value;
        message = value == null ? '已取消，未收到结果。' : null;
      });
    } on FormatException {
      if (mounted && client == c) {
        setState(() {
          busy = false;
          message = manual
              ? '请按参数说明填写 JSON 对象，检查字段、类型和隐私内容。'
              : '请填写简短目标并去掉链接和敏感内容。';
        });
      }
    } catch (_) {
      if (mounted && client == c) reset('连接失效或执行未完成。请先核实外部结果，不要重复操作。');
    }
  }

  Future<String?> use(String arg) async {
    final c = client, t = tool, r = run;
    if (c == null || t == null || !here || r?.phase != RunPhase.running) {
      return null;
    }
    try {
      final value = await c.call(t, arg);
      return here && run == r && client == c && r?.phase == RunPhase.running
          ? value
          : null;
    } on FormatException {
      rethrow;
    } catch (_) {
      if (mounted && client == c) reset('调用未完成，连接已关闭。请自行核实外部状态。');
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = client, t = tool, r = run;
    final enabled = active && !busy;
    var supported = true;
    if (t != null) {
      try {
        t.fields;
      } catch (_) {
        supported = false;
      }
    }
    return Scaffold(
      appBar: AppBar(title: const Text('外部工具')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!active)
                const Text('当前对话已切换，请返回。')
              else if (c == null || busy && t == null) ...[
                Text(
                  '连接 MCP 服务',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 10),
                const Text(
                  '仅支持无需登录的公网 HTTPS 服务。请勿填写含密钥的地址。连接仅在本页有效，退到后台或超时后失效。',
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: address,
                  enabled: enabled,
                  maxLength: 512,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: '服务地址',
                    hintText: 'https://example.org/mcp',
                    border: OutlineInputBorder(),
                  ),
                ),
                FilledButton(
                  onPressed: enabled ? connect : null,
                  child: Text(busy ? '等待确认或正在连接…' : '核对地址并获取列表'),
                ),
                if (busy)
                  TextButton(onPressed: reset, child: const Text('取消连接')),
              ] else ...[
                Text(
                  address.text.trim(),
                  style: TextStyle(color: accent(context)),
                ),
                const SizedBox(height: 8),
                if (t == null) ...[
                  Text('可用工具 · ${c.tools.length}', style: rowTitle),
                  const Text('说明由外部服务提供。选择一个工具后，再决定是否调用。'),
                  for (final item in c.tools)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(item.name),
                      subtitle: Text(
                        item.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => choose(item),
                    ),
                ] else ...[
                  Text(t.name, style: Theme.of(context).textTheme.titleLarge),
                  if (r == null) ...[
                    Text(
                      t.description,
                      maxLines: 5,
                      overflow: TextOverflow.ellipsis,
                    ),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: const Text('查看服务端参数说明'),
                      children: [SelectableText(t.schema)],
                    ),
                    if (!supported)
                      const Text('此工具的参数结构暂不支持。请选择仅含基础字段的工具。')
                    else ...[
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('手动填写 JSON 参数'),
                        value: manual,
                        onChanged: busy
                            ? null
                            : (v) => setState(() {
                                manual = v;
                                input.clear();
                                message = null;
                                result = null;
                              }),
                      ),
                      Text(
                        manual
                            ? '参数将直接交给该服务，模型不参与。'
                            : '模型只看到本次目标、工具名和参数类型。模型会提议下一步，每次调用前都要核对，可能多次计费。',
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: input,
                        enabled: enabled,
                        maxLength: manual ? 4096 : 1000,
                        minLines: 2,
                        maxLines: 5,
                        autocorrect: false,
                        enableSuggestions: false,
                        enableIMEPersonalizedLearning: false,
                        decoration: InputDecoration(
                          labelText: manual ? '参数对象' : '本次目标',
                          hintText: manual ? '{"q":"示例"}' : '描述希望工具完成的事',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      FilledButton(
                        onPressed: enabled ? invoke : null,
                        child: Text(manual ? '核对并调用' : '请模型规划'),
                      ),
                      if (result != null) ...[
                        Text('工具返回 · 未核实', style: rowTitle),
                        SelectableText(result!),
                      ],
                    ],
                    TextButton(
                      onPressed: enabled
                          ? () => setState(() {
                              tool = null;
                              message = null;
                              result = null;
                            })
                          : null,
                      child: const Text('返回工具列表'),
                    ),
                  ] else ...[
                    SelectableText(r.goal),
                    if (!r.closed)
                      AgentCard(
                        key: ObjectKey(r),
                        run: r,
                        current: () => active && client == c,
                        external: use,
                        prepare: (prompt) async {
                          if (!here || !c.active) return null;
                          final op = await widget.prepare(prompt);
                          return op == null || !here || !c.active
                              ? null
                              : () async =>
                                    here && c.active ? await op() : null;
                        },
                        finish: () {
                          if (!mounted || client != c || run != r) return;
                          if (r.answer == null) {
                            reset('已停止，连接已关闭。已发送的操作无法撤回。');
                            return;
                          }
                          setState(() {});
                        },
                      )
                    else ...[
                      TaskSteps(r),
                      SelectableText(r.answer ?? '未完成'),
                      TextButton(
                        onPressed: () => choose(t),
                        child: const Text('新的任务'),
                      ),
                    ],
                  ],
                ],
                TextButton(onPressed: reset, child: const Text('断开连接')),
              ],
              if (message != null)
                Text(message!, style: TextStyle(color: accent(context))),
            ],
          ),
        ),
      ),
    );
  }
}
