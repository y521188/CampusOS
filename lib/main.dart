import 'package:flutter/material.dart';

import 'bootstrap.dart';
import 'presentation/home.dart';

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
  runApp(CampusApp(workspace: mobileWorkspace(), mode: theme));
}
