import 'package:material_ui/material_ui.dart';

abstract final class AppColors {
  // Семантические цвета
  static const success = Color(0xFF22C55E);
  static const error = Color(0xFFEF4444);
  static const warning = Color(0xFFF59E0B);

  // Светлая тема
  static const lightBackground = Color(0xFFF7F8FC);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightSurfaceVariant = Color(0xFFF3F4FA);
  static const lightPrimary = Color(0xFF5935E8);
  static const lightPrimaryContainer = Color(0xFFEEE9FF);
  static const lightText = Color(0xFF111827);
  static const lightTextSecondary = Color(0xFF6B7280);
  static const lightBorder = Color(0xFFE5E7EB);

  // Тёмная тема
  static const darkBackground = Color(0xFF0F1424);
  static const darkSurface = Color(0xFF171D30);
  static const darkSurfaceVariant = Color(0xFF222A40);
  static const darkPrimary = Color(0xFFA78BFA);
  static const darkPrimaryContainer = Color(0xFF34265F);
  static const darkText = Color(0xFFF5F6FA);
  static const darkTextSecondary = Color(0xFFA3ABC0);
  static const darkBorder = Color(0xFF30384E);
}
