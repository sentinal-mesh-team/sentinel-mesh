enum AppThemeMode { system, light, dark }

final class AppSettings {
  const AppSettings({
    required this.deviceName,
    required this.locationEnabled,
    required this.shareCoordinates,
    required this.updateSeconds,
    required this.themeMode,
  });
  const AppSettings.defaults()
    : deviceName = 'Моё устройство',
      locationEnabled = true,
      shareCoordinates = true,
      updateSeconds = 30,
      themeMode = AppThemeMode.system;

  final String deviceName;
  final bool locationEnabled;
  final bool shareCoordinates;
  final int updateSeconds;
  final AppThemeMode themeMode;

  AppSettings copyWith({
    String? deviceName,
    bool? locationEnabled,
    bool? shareCoordinates,
    int? updateSeconds,
    AppThemeMode? themeMode,
  }) => AppSettings(
    deviceName: deviceName ?? this.deviceName,
    locationEnabled: locationEnabled ?? this.locationEnabled,
    shareCoordinates: shareCoordinates ?? this.shareCoordinates,
    updateSeconds: updateSeconds ?? this.updateSeconds,
    themeMode: themeMode ?? this.themeMode,
  );
}
