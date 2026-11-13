import 'package:flutter/material.dart';

class AppTheme {
  static final dark = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,

    scaffoldBackgroundColor: const Color(0xFF101820),

    colorScheme: const ColorScheme.dark(
      primary: Color(0xFF00D4A0),
      secondary: Color.fromARGB(229, 196, 84, 4),
      surface: Color(0xFF1B2833),
      error: Color(0xFFFF5252),
    ),

    appBarTheme: const AppBarTheme(
      backgroundColor: Color.fromARGB(255, 204, 226, 5),
      centerTitle: false,
      elevation: 5,
    ),

    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: Color.fromARGB(255, 255, 255, 5),
      elevation: 5,
    ),

    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
  );
}
