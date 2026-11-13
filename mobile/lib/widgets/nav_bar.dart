import 'package:flutter/material.dart';

class NavBar extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  const NavBar({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return NavigationBar(
      selectedIndex: selectedIndex,
      onDestinationSelected: onSelected,
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.network_cell),
          label: 'Сеть',
        ),
        NavigationDestination(
          icon: Icon(Icons.chat),
          label: 'Чаты',
        ),
        NavigationDestination(
          icon: Icon(Icons.settings),
          label: 'Настройки',
        ),
      ],
    );
  }
}