enum AppThemeMode { system, light, dark }

final class AppSettings {
  const AppSettings({
    required this.locationEnabled,
    required this.shareCoordinates,
    required this.updateSeconds,
    required this.themeMode,
  });
  const AppSettings.defaults()
    : locationEnabled = true,
      shareCoordinates = false,
      updateSeconds = 30,
      themeMode = AppThemeMode.system;

  final bool locationEnabled;
  final bool shareCoordinates;
  final int updateSeconds;
  final AppThemeMode themeMode;

  AppSettings copyWith({
    bool? locationEnabled,
    bool? shareCoordinates,
    int? updateSeconds,
    AppThemeMode? themeMode,
  }) => AppSettings(
    locationEnabled: locationEnabled ?? this.locationEnabled,
    shareCoordinates: shareCoordinates ?? this.shareCoordinates,
    updateSeconds: updateSeconds ?? this.updateSeconds,
    themeMode: themeMode ?? this.themeMode,
  );
}
