import 'package:material_ui/material_ui.dart';
import 'package:mobile/app/theme/app_colors.dart';
import 'package:mobile/app/theme/app_typography.dart';

class AppTheme {
  static final light = ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,

    scaffoldBackgroundColor: AppColors.lightBackground,

    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.lightSurface,
      centerTitle: false,
      elevation: 5,
    ),

    navigationBarTheme: NavigationBarThemeData(
      height: 72,

      elevation: 0,
      surfaceTintColor: Colors.transparent,

      backgroundColor: AppColors.lightSurface,
      indicatorColor: AppColors.lightPrimaryContainer,
      indicatorShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      iconTheme: WidgetStateProperty.resolveWith<IconThemeData>((states) {
        final selected = states.contains(WidgetState.selected);

        return IconThemeData(
          size: 24,
          color: selected
              ? AppColors.lightPrimary
              : AppColors.lightTextSecondary,
        );
      }),

      labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((states) {
        final selected = states.contains(WidgetState.selected);

        return AppTypography.textTheme.labelMedium!.copyWith(
          color: selected
              ? AppColors.lightPrimary
              : AppColors.lightTextSecondary,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        );
      }),
    ),

    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
  );
}
