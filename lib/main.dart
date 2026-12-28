import 'package:flutter/material.dart';

import 'bootstrap.dart';
import 'presentation/design.dart';
import 'presentation/home.dart';
import 'presentation/model_chat.dart';
import 'services/reasoning_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final choice = await appearance();
  final theme = ValueNotifier(
    ThemeMode.values.firstWhere(
      (m) => m.name == choice,
      orElse: () => ThemeMode.system,
    ),
  );
  theme.addListener(() {
    appearance(theme.value.name);
  });
  final style = ValueNotifier(
    await appearance('style') == 'glass'
        ? CampusStyle.glass
        : CampusStyle.simple,
  );
  style.addListener(() => appearance(style.value.name));
  runApp(configuredCampusApp(theme, style));
}

Widget configuredCampusApp(
  ValueNotifier<ThemeMode> mode,
  ValueNotifier<CampusStyle> style,
) => ModelScope(
  prompts: promptLibrary,
  session: ModelSession(
    modelProviders(),
    approveModelText,
    requestWithEffort: approveModelWithEffort,
    reasoningLevels: reasoningLevels,
    requestStream: approveModelStream,
    supportsStream: supportsModelStream,
    requestAgentTools: approveAgentTools,
    supportsAgentTools: supportsAgentTools,
    requestWorker: approveWorker,
    taskQueue: pendingTasks,
  ),
  child: CampusApp(workspace: mobileWorkspace(), mode: mode, style: style),
);
