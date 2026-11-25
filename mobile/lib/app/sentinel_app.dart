import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../presentation/material.dart';
import '../domain/models/app_settings.dart';
import '../domain/repositories/local_profile_repository.dart';
import 'app_dependencies.dart';
import 'app_routes.dart';
import 'providers.dart';
import 'theme/app_theme.dart';

class MyApp extends StatelessWidget {
  const MyApp({super.key, this.dependencies, this.localProfileRepository});
  final AppDependencies? dependencies;
  final LocalProfileRepository? localProfileRepository;

  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [
      if (dependencies != null)
        appDependenciesProvider.overrideWithValue(dependencies!),
      if (localProfileRepository != null)
        localProfileRepositoryProvider.overrideWithValue(
          localProfileRepository,
        ),
    ],
    child: const _AppView(),
  );
}

class _AppView extends ConsumerWidget {
  const _AppView();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref
        .watch(settingsProvider)
        .maybeWhen(
          data: (settings) => switch (settings.themeMode) {
            AppThemeMode.system => ThemeMode.system,
            AppThemeMode.light => ThemeMode.light,
            AppThemeMode.dark => ThemeMode.dark,
          },
          orElse: () => ThemeMode.system,
        );
    return MaterialApp.router(
      title: 'Sentinel Mesh',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: mode,
      routerConfig: appRouter,
    );
  }
}
