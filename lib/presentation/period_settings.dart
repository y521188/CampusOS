import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design.dart';

const maxPeriods = 20;
String clockText(int minutes) => '${two(minutes ~/ 60)}:${two(minutes % 60)}';

class PeriodPlan {
  const PeriodPlan({this.count = maxPeriods, this.visible = false, this.times = const {}});
  final int count;
  final bool visible;
  final Map<int, (int, int)> times;

  PeriodPlan include(int last) =>
      count >= last ? this : PeriodPlan(count: last, visible: visible, times: times);

  List get data => [
    count,
    visible,
    for (final e in times.entries) [e.key, e.value.$1, e.value.$2],
  ];

  factory PeriodPlan.read(List data) {
    final int count = data[0];
    if (count < 1 || count > maxPeriods) throw const FormatException();
    final slots = <int, (int, int)>{};
    for (final r in data.skip(2)) {
      final int n = r[0], a = r[1], b = r[2];
      if (n < 1 || n > maxPeriods || a < 0 || a >= b || b >= 1440) throw const FormatException();
      slots[n] = (a, b);
    }
    return PeriodPlan(count: count, visible: data[1], times: slots);
  }

  double get width => visible ? 48 : 26;
  double get height => visible ? 62 : 54;

  Widget number(BuildContext context, int n) {
    final slot = times[n];
    return Container(
      height: height,
      alignment: Alignment.center,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$n', style: const TextStyle(fontWeight: FontWeight.w600)),
            if (visible && slot != null)
              Text(
                '${clockText(slot.$1)}\n${clockText(slot.$2)}',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted(context), height: 1.2, fontSize: 11),
              ),
          ],
        ),
      ),
    );
  }
}

class PeriodSettings extends StatefulWidget {
  const PeriodSettings(this.plan, this.minimum, {super.key});
  final PeriodPlan plan;
  final int minimum;
  @override
  State<PeriodSettings> createState() => _PeriodSettingsState();
}

class _PeriodSettingsState extends State<PeriodSettings> {
  late int count = widget.plan.count;
  late bool visible = widget.plan.visible;
  String? error;
  late final fields = List.generate(maxPeriods * 2, (i) {
    final slot = widget.plan.times[1 + i ~/ 2];
    return TextEditingController(text: slot == null ? '' : clockText(i.isEven ? slot.$1 : slot.$2));
  });

  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }

  int? parse(String s) {
    final match = RegExp(r'^(\d{1,2}):?(\d{2})$').firstMatch(s);
    if (match == null) return null;
    final hour = int.parse(match[1]!), minute = int.parse(match[2]!);
    return hour < 24 && minute < 60 ? hour * 60 + minute : null;
  }

  void reject(String message) => setState(() => error = message);

  void save() {
    final slots = <int, (int, int)>{};
    int previous = 0;
    for (int n = 1; n <= maxPeriods; n++) {
      final start = fields[2 * n - 2].text, end = fields[2 * n - 1].text;
      if (start.isEmpty && end.isEmpty) continue;
      final a = parse(start), b = parse(end);
      final target = n > count ? '第 $n 节已隐藏，请增加节数后调整。' : '第 $n 节';
      if (a == null || b == null) return reject('$target 请填写完整时间，如 08:00 和 08:45。');
      if (a >= b) return reject('$target 下课时间须晚于上课时间。');
      if (a < previous) return reject('$target 上课时间不能早于前一节下课时间。');
      previous = b;
      slots[n] = (a, b);
    }
    Navigator.pop(context, PeriodPlan(count: count, visible: visible, times: slots));
  }

  Future<void> choose(int i) async {
    final previous = i > 0 ? parse(fields[i - 1].text) : null;
    final minutes =
        parse(fields[i].text) ?? (previous == null ? 480 : previous + (i.isEven ? 10 : 45)).clamp(0, 1439);
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
      helpText: '第 ${1 + i ~/ 2} 节${i.isEven ? "上课" : "下课"}时间',
      cancelText: '取消',
      confirmText: '确定',
      hourLabelText: '时',
      minuteLabelText: '分',
      builder: (c, child) =>
          MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (mounted && picked != null) {
      fields[i].text = clockText(picked.hour * 60 + picked.minute);
      setState(() => error = null);
    }
  }

  Widget field(int i) {
    final title = '第 ${1 + i ~/ 2} 节${i.isEven ? "上课" : "下课"}时间';
    return Expanded(
      child: Semantics(
        label: title,
        child: TextField(
          controller: fields[i],
          keyboardType: TextInputType.number,
          textInputAction: i == 2 * count - 1 ? TextInputAction.done : TextInputAction.next,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp('[0-9:]')),
            LengthLimitingTextInputFormatter(5),
            TextInputFormatter.withFunction((old, next) {
              final s = next.text;
              if (s.length != 4 ||
                  s.contains(':') ||
                  old.text.length == 5 && old.text.replaceAll(':', '') == s) {
                return next;
              }
              return TextEditingValue(
                text: '${s.substring(0, 2)}:${s.substring(2)}',
                selection: const TextSelection.collapsed(offset: 5),
              );
            }),
          ],
          onChanged: (_) {
            if (error != null) setState(() => error = null);
          },
          onTap: () =>
              fields[i].selection = TextSelection(baseOffset: 0, extentOffset: fields[i].text.length),
          style: const TextStyle(fontSize: 15),
          decoration: InputDecoration(
            hintText: '--:--',
            filled: true,
            fillColor: accent(context).withValues(alpha: .055),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            contentPadding: const EdgeInsets.only(left: 10, top: 12, bottom: 12),
            suffixIconConstraints: const BoxConstraints(minWidth: 36),
            suffixIcon: IconButton(
              tooltip: '选择$title',
              onPressed: () => choose(i),
              icon: const Icon(Icons.schedule, size: 18),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final min = widget.minimum;
    final labels = TextStyle(color: muted(context), fontSize: 13);
    return Scaffold(
      appBar: AppBar(
        title: const Text('作息设置'),
        actions: [TextButton(onPressed: save, child: const Text('保存'))],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(pageInset),
                children: [
                  SurfacePanel(
                    Column(
                      children: [
                        ListTile(
                          title: const Text('每天节数'),
                          subtitle: Text(min > 1 ? '已有课程排到第 $min 节' : '周一至周日共用', style: labels),
                          trailing: DropdownButtonHideUnderline(
                            child: DropdownButton<int>(
                              value: count,
                              alignment: Alignment.center,
                              menuMaxHeight: 320,
                              items: [
                                for (int n = min; n <= maxPeriods; n++)
                                  DropdownMenuItem(value: n, child: Text('$n 节')),
                              ],
                              onChanged: (n) {
                                if (n == null) return;
                                setState(() {
                                  count = n;
                                  error = null;
                                });
                              },
                            ),
                          ),
                        ),
                        Divider(height: 1, indent: 16, endIndent: 16, color: line(context)),
                        SwitchListTile(
                          title: const Text('显示上下课时间'),
                          subtitle: Text('显示在课表左侧的节次下方', style: labels),
                          value: visible,
                          onChanged: (v) => setState(() => visible = v),
                        ),
                      ],
                    ),
                    radius: panelRadius,
                  ),
                  const SizedBox(height: 22),
                  Text('输入四位数字或点时钟选择时间。整节留空可跳过。', style: labels),
                  const SizedBox(height: 10),
                  SurfacePanel(
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 14, 10, 6),
                      child: Column(
                        children: [
                          DefaultTextStyle(
                            style: labels,
                            child: const Row(
                              children: [
                                SizedBox(width: 44, child: Text('节次', textAlign: TextAlign.center)),
                                Expanded(child: Text('上课', textAlign: TextAlign.center)),
                                Expanded(child: Text('下课', textAlign: TextAlign.center)),
                              ],
                            ),
                          ),
                          for (int i = 0; i < count; i++)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 44,
                                    child: Text(
                                      '${i + 1}',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  field(i * 2),
                                  const SizedBox(width: 8),
                                  field(i * 2 + 1),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    radius: panelRadius,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
