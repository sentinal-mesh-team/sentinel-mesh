import 'dart:async';
import '../presentation/material.dart';
import '../presentation/widgets.dart';
import '../features/chats/presentation/chats_screen.dart';
import '../features/map/presentation/map_screen.dart';
import '../features/network/presentation/network_screen.dart';
import '../domain/repositories/notification_gateway.dart';
import 'app_dependencies.dart';
import 'app_routes.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;
  StreamSubscription<NotificationIntent>? _actions;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final services = AppScope.of(context);
    _actions ??= services.notifications.actions.listen((intent) {
      if (!mounted) {
        return;
      }
      switch (intent.action) {
        case NotificationAction.stopGeo:
          unawaited(runUiAction(context, services.map.stopSharing));
        case NotificationAction.stopMesh:
          unawaited(services.mesh.setEnabled(false));
        case NotificationAction.openChat:
          if (intent.peerId != null) {
            openChat(context, services.mesh.participant(intent.peerId!));
          }
      }
    });
  }

  @override
  void dispose() {
    unawaited(_actions?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ContentWidth(
      child: IndexedStack(
        index: _index,
        children: const [ChatsScreen(), MapScreen(), NetworkScreen()],
      ),
    ),
    bottomNavigationBar: ContentWidth(
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(26),
            child: NavigationBar(
              height: 72,
              backgroundColor: Colors.transparent,
              elevation: 0,
              indicatorColor: Theme.of(context).colorScheme.primaryContainer,
              selectedIndex: _index,
              onDestinationSelected: (value) => setState(() => _index = value),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.chat_bubble_outline_rounded),
                  selectedIcon: Icon(Icons.chat_bubble_rounded),
                  label: 'Чаты',
                ),
                NavigationDestination(
                  icon: Icon(Icons.map_outlined),
                  selectedIcon: Icon(Icons.map_rounded),
                  label: 'Карта',
                ),
                NavigationDestination(
                  icon: Icon(Icons.hub_outlined),
                  selectedIcon: Icon(Icons.hub_rounded),
                  label: 'Сеть',
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
