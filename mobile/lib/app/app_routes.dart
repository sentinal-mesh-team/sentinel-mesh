import 'package:go_router/go_router.dart';

import '../features/chat/presentation/chat_screen.dart';
import '../features/map/presentation/map_screen.dart';
import '../features/network/presentation/network_screen.dart';
import '../features/offline_maps/presentation/offline_maps_screen.dart';
import '../features/settings/presentation/settings_screen.dart';
import 'app_shell.dart';

final appRouter = GoRouter(
  initialLocation: '/map',
  routes: [
    ShellRoute(
      builder: (context, state, child) =>
          AppShell(path: state.uri.path, child: child),
      routes: [
        GoRoute(path: '/map', builder: (_, _) => const MapScreen()),
        GoRoute(
          path: '/offline-maps',
          builder: (_, _) => const OfflineMapsScreen(),
        ),
        GoRoute(path: '/network', builder: (_, _) => const NetworkScreen()),
        GoRoute(
          path: '/network/chat/:nodeId',
          builder: (context, state) =>
              ChatScreen(nodeId: state.pathParameters['nodeId']!),
        ),
        GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
      ],
    ),
  ],
);
