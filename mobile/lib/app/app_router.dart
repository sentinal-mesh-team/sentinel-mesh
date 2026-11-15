import 'package:go_router/go_router.dart';
import 'package:mobile/app/main_screen.dart';
import 'package:mobile/features/chats/presentation/screens/chats_screen.dart';
import 'package:mobile/features/network/presentation/network_screen.dart';
import 'package:mobile/features/settings/presentation/settings_screen.dart';

final appRouter = GoRouter(
  initialLocation: 'network',

  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, navigationShell) {
        return MainScreen(navigationShell: navigationShell);
      },

      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/network',
              builder: (context, state) => const NetworkScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/chats',
              builder: (context, state) => const ChatsScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/settings',
              builder: (context, state) => const SettingsScreen(),
            ),
          ],
        ),
      ],
    ),
  ],
);
