import 'dart:async';
import '../presentation/material.dart';
import 'app_dependencies.dart';
import 'app_shell.dart';
import 'theme/app_theme.dart';

class MyApp extends StatefulWidget {
  const MyApp({super.key, this.dependencies});
  final AppDependencies? dependencies;
  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late final AppDependencies services =
      widget.dependencies ?? AppDependencies.demo();
  @override
  void dispose() {
    if (widget.dependencies == null) {
      unawaited(services.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppScope(
    services: services,
    child: ValueListenableBuilder<ThemeMode>(
      valueListenable: services.themeMode,
      builder: (context, mode, _) => MaterialApp(
        title: 'Sentinel Mesh',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        home: const AppShell(),
      ),
    ),
  );
}
