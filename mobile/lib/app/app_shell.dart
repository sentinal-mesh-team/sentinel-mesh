import 'package:go_router/go_router.dart';

import '../presentation/adaptive_layout.dart';
import '../presentation/material.dart';
import '../presentation/widgets.dart';

class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.path, required this.child});
  final String path;
  final Widget child;
  static const paths = ['/map', '/offline-maps', '/network', '/settings'];

  /// Chat dialogues live under /network/chat/:nodeId and keep the Network
  /// tab selected.
  static int _selectedIndex(String path) {
    if (path.startsWith('/network')) return 2;
    return paths.indexOf(path).clamp(0, paths.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    final index = _selectedIndex(path);
    return LayoutBuilder(
      builder: (context, constraints) {
        final rail = AdaptiveBreakpoints.useRail(
          constraints.maxWidth,
          constraints.maxHeight,
        );
        final extended = AdaptiveBreakpoints.extendRail(
          constraints.maxWidth,
          constraints.maxHeight,
        );
        return Scaffold(
          body: SafeArea(
            bottom: rail,
            child: rail
                ? Row(
                    children: [
                      NavigationRail(
                        selectedIndex: index,
                        extended: extended,
                        minExtendedWidth: 220,
                        labelType: extended
                            ? NavigationRailLabelType.none
                            : NavigationRailLabelType.all,
                        backgroundColor: Theme.of(context).colorScheme.surface,
                        onDestinationSelected: (value) =>
                            context.go(paths[value]),
                        destinations: const [
                          NavigationRailDestination(
                            icon: Icon(Icons.map_outlined),
                            selectedIcon: Icon(Icons.map_rounded),
                            label: Text('Карта'),
                          ),
                          NavigationRailDestination(
                            icon: Icon(Icons.download_for_offline_outlined),
                            selectedIcon: Icon(
                              Icons.download_for_offline_rounded,
                            ),
                            label: Text('Офлайн'),
                          ),
                          NavigationRailDestination(
                            icon: Icon(Icons.hub_outlined),
                            selectedIcon: Icon(Icons.hub_rounded),
                            label: Text('Сеть'),
                          ),
                          NavigationRailDestination(
                            icon: Icon(Icons.settings_outlined),
                            selectedIcon: Icon(Icons.settings_rounded),
                            label: Text('Настройки'),
                          ),
                        ],
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(
                        child: ContentWidth(maxWidth: 1440, child: child),
                      ),
                    ],
                  )
                : ContentWidth(maxWidth: 720, child: child),
          ),
          bottomNavigationBar: rail
              ? null
              : ContentWidth(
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
                          indicatorColor: Theme.of(
                            context,
                          ).colorScheme.primaryContainer,
                          selectedIndex: index,
                          onDestinationSelected: (value) =>
                              context.go(paths[value]),
                          destinations: const [
                            NavigationDestination(
                              icon: Icon(Icons.map_outlined),
                              selectedIcon: Icon(Icons.map_rounded),
                              label: 'Карта',
                            ),
                            NavigationDestination(
                              icon: Icon(Icons.download_for_offline_outlined),
                              selectedIcon: Icon(
                                Icons.download_for_offline_rounded,
                              ),
                              label: 'Офлайн',
                            ),
                            NavigationDestination(
                              icon: Icon(Icons.hub_outlined),
                              selectedIcon: Icon(Icons.hub_rounded),
                              label: 'Сеть',
                            ),
                            NavigationDestination(
                              icon: Icon(Icons.settings_outlined),
                              selectedIcon: Icon(Icons.settings_rounded),
                              label: 'Настройки',
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}
