import 'package:flutter/material.dart';

import '../widgets/nav_bar.dart';
import '../screens/settings_screen.dart';
import '../screens/chats_screen.dart';
import '../screens/network_screen.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int selectedIndex = 0;

  final List<Widget> pages = const [
    NetworkScreen(),
    ChatsScreen(),
    SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Верхняя панель")),
      body: IndexedStack(index: selectedIndex, children: pages),
      bottomNavigationBar: NavBar(
        selectedIndex: selectedIndex,
        onSelected: (index) {
          setState(() => selectedIndex = index);
        },
      ),
    );
  }
}
