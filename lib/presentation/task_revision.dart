import 'package:flutter/material.dart';

import '../services/agent_run.dart';
import 'design.dart';

typedef RevisionChoice = ({bool takeOver, String text});

Future<RevisionChoice?> editTaskRevision(
  BuildContext context,
  AgentRun run,
  String? rejected,
) => showModalBottomSheet<RevisionChoice>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _RevisionSheet(run, rejected),
);

class _RevisionSheet extends StatefulWidget {
  const _RevisionSheet(this.run, this.rejected);
  final AgentRun run;
  final String? rejected;

  @override
  State<_RevisionSheet> createState() => _RevisionSheetState();
}

class _RevisionSheetState extends State<_RevisionSheet> {
  final editor = TextEditingController();
  String? reviewed;

  @override
  void dispose() {
    editor.dispose();
    super.dispose();
  }

  void finish(RevisionChoice? result) {
    if (ModalRoute.isCurrentOf(context) == true) Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext c) {
    final run = widget.run;
    final rejected = widget.rejected;
    final text = editor.text.trim();
    final preview = reviewed;
    final scope = run.results.isEmpty
        ? '目标和全部要求'
        : '目标、${run.results.length} 条资料和全部要求';
    const limit = AgentRun.maxRevisionUnits;
    final error = text.isEmpty
        ? null
        : text.length > limit
        ? '请精简到 $limit 字以内，部分符号按两位计算。'
        : !AgentRun.validRevisionText(editor.text)
        ? '请去掉链接、敏感信息或特殊控制字符。'
        : run.revisions.contains(text)
        ? '本次任务已有这条要求。'
        : null;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                preview == null ? '补充要求' : '核对补充要求',
                style: Theme.of(c).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              if (rejected != null)
                Text(
                  '已拒绝「$rejected」，任务已暂停。',
                  style: TextStyle(color: accent(c)),
                ),
              const SizedBox(height: 8),
              if (preview == null) ...[
                TextField(
                  controller: editor,
                  minLines: 3,
                  maxLines: 6,
                  autocorrect: false,
                  enableIMEPersonalizedLearning: false,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: '希望 AI 接下来怎么做？',
                    counterText: '${text.length} / $limit',
                    errorText: error,
                    errorMaxLines: 3,
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (text.isEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ActionChip(
                      avatar: const Icon(Icons.alt_route_rounded, size: 18),
                      label: const Text('换个方法'),
                      onPressed: () => setState(() {
                        editor.text = rejected == null
                            ? '请换一种方法，优先使用已核对的资料。'
                            : '请换一种方法，不要再用「$rejected」。';
                        editor.selection = TextSelection.collapsed(
                          offset: editor.text.length,
                        );
                      }),
                    ),
                  ),
                const Text('请勿填写网址、密钥或个人信息。要求只用于本次任务。'),
              ] else ...[
                Text('原目标', style: TextStyle(color: muted(c))),
                SelectableText(run.goal),
                const SizedBox(height: 12),
                Text('新增要求', style: TextStyle(color: muted(c))),
                SelectableText(preview, style: rowTitle),
                const SizedBox(height: 12),
                Text('加入后仍会暂停。继续时需核对$scope，确认后才发给模型。不带入其他对话或记忆。'),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: text.isEmpty || error != null
                    ? null
                    : () {
                        if (editor.text.trim() != text ||
                            !AgentRun.validRevisionText(editor.text)) {
                          return;
                        }
                        if (preview == null) {
                          FocusScope.of(c).unfocus();
                          setState(() => reviewed = text);
                        } else if (preview == text) {
                          finish((takeOver: false, text: preview));
                        }
                      },
                child: Text(preview == null ? '核对要求' : '仅加入本次任务'),
              ),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: preview == null
                        ? () => finish(null)
                        : () => setState(() => reviewed = null),
                    child: Text(preview == null ? '保持暂停' : '返回修改'),
                  ),
                  TextButton(
                    onPressed: () => finish((takeOver: true, text: '')),
                    child: const Text('停止并接管'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
