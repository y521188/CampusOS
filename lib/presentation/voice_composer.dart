import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design.dart';

/// A text input accessory. Only the native side can grant microphone access
/// or authorize a system recognizer. The widget has no send callback.
class VoiceComposer extends StatefulWidget {
  const VoiceComposer({
    required this.controller,
    required this.field,
    required this.sendButton,
    required this.enabled,
    super.key,
  });
  final TextEditingController controller;
  final Widget field;
  final Widget sendButton;
  final bool enabled;

  @override
  State<VoiceComposer> createState() => _VoiceComposerState();
}

class _VoiceComposerState extends State<VoiceComposer>
    with WidgetsBindingObserver {
  static const channel = MethodChannel('org.campusos/dictation');
  static int sequence = 0;
  int? capture;
  late TextEditingValue draft;
  bool cancel = false, released = false;
  String preview = '';
  String? result;
  double? level;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) abort();
  }

  @override
  void didUpdateWidget(VoiceComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled || oldWidget.controller != widget.controller) abort();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && capture != null) setState(abort);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    abort();
    super.dispose();
  }

  void hint(String text) {
    final bottom = MediaQuery.textScalerOf(context).scale(20) + 66;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(16, 0, 16, bottom),
          content: Text(text),
        ),
      );
  }

  Future<void> signal(String action, int id) async {
    try {
      await channel.invokeMethod<void>(action, id);
    } on Exception {
      if (capture == id) setState(abort);
    }
  }

  void abort() {
    final id = capture;
    if (id == null) return;
    capture = null;
    channel.setMethodCallHandler(null);
    preview = '';
    result = null;
    signal('cancel', id);
  }

  Future<void> begin(LongPressStartDetails _) async {
    if (!widget.enabled || capture != null) return;
    final id = ++sequence;
    draft = widget.controller.value;
    setState(() {
      capture = id;
      cancel = released = false;
      level = null;
      preview = '正在启动麦克风…';
    });
    channel.setMethodCallHandler((call) async {
      if (capture != id || released || call.arguments['id'] != id) return;
      final value = call.arguments['value'];
      setState(() {
        switch (call.method) {
          case 'ready':
            preview = value == true ? '正在听 · 设备端' : '正在听 · 系统识别';
          case 'partial':
            preview = value as String;
          case 'level':
            level = value as double;
        }
      });
    });
    Map<String, dynamic>? data;
    try {
      data = await channel.invokeMapMethod<String, dynamic>('begin', id);
    } on Exception {
      // An older host can still use keyboard input.
    }
    if (capture != id) return;
    final text = data?['text'];
    if (data?['status'] == 'ok' && text is String && text.trim().isNotEmpty) {
      setState(() {
        result = preview = text.trim();
        if (released) insertText();
      });
      return;
    }
    setState(abort);
    final message = switch (data?['status']) {
      'cancelled' => null,
      'confirm' => '允许后请再次按住说话',
      'permission' => '请检查 CampusOS 和系统语音服务的麦克风权限，再按住说话',
      'empty' => '没听清，请再试一次',
      'busy' || 'audio' => '麦克风或语音服务正忙，请稍后再试',
      'localFailed' => '设备端识别失败。再次按住可选择系统识别。',
      'timeout' || 'failed' => '语音识别未完成，请重试或用键盘输入',
      _ => '此设备没有可用的语音识别服务，请用键盘输入',
    };
    if (message != null) hint(message);
  }

  void insertText() {
    final text = result!;
    abort();
    final controller = widget.controller;
    if (controller.text != draft.text ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    final caret = draft.selection.isValid
        ? draft.selection.end
        : draft.text.length;
    if (draft.text.length + text.length > 8000) {
      hint('填入后会超过 8000 字，请缩短原文再试');
      return;
    }
    controller.value = TextEditingValue(
      text: draft.text.replaceRange(caret, caret, text),
      selection: TextSelection.collapsed(offset: caret + text.length),
    );
  }

  void end(LongPressEndDetails _) {
    final id = capture;
    if (id == null || released) return;
    if (cancel) return setState(abort);
    if (result != null) return setState(insertText);
    setState(() => released = true);
    signal('finish', id);
  }

  @override
  Widget build(BuildContext c) => TextFieldTapRegion(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
      decoration: BoxDecoration(
        color: paper(c),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: line(c)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .045),
            blurRadius: 18,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: bar(c),
    ),
  );

  Widget bar(BuildContext c) {
    final active = capture != null;
    final color = cancel && active ? Theme.of(c).colorScheme.error : accent(c);
    final icon = cancel || released ? Icons.close : Icons.mic;
    final idle = widget.enabled ? ink(c) : Theme.of(c).disabledColor;
    return Row(
      children: [
        Expanded(
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Visibility(
                visible: !active,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: true,
                child: widget.field,
              ),
              if (active)
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      released ? '正在转成文字…' : preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(
                      value: released ? null : level ?? 0,
                      color: color,
                    ),
                    if (!released)
                      Text(
                        cancel ? '松开取消' : '松开填入 · 上滑取消',
                        style: TextStyle(fontSize: 12, color: color),
                      ),
                  ],
                ),
            ],
          ),
        ),
        Semantics(
          label: '按住说话',
          button: true,
          enabled: widget.enabled,
          child: Listener(
            onPointerCancel: (_) {
              if (capture != null) setState(abort);
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: !widget.enabled
                  ? null
                  : () {
                      if (released && active) {
                        setState(abort);
                        return;
                      }
                      hint('按住说话，松开填入草稿，上滑取消');
                    },
              onLongPressStart: widget.enabled ? begin : null,
              onLongPressMoveUpdate: (details) {
                if (capture != null && !released) {
                  setState(() => cancel = details.offsetFromOrigin.dy < -48);
                }
              },
              onLongPressEnd: end,
              child: SizedBox.square(
                dimension: 48,
                child: Icon(
                  active ? icon : Icons.mic_none_rounded,
                  color: active ? color : idle,
                ),
              ),
            ),
          ),
        ),
        if (active) const SizedBox(width: 48) else widget.sendButton,
      ],
    );
  }
}
