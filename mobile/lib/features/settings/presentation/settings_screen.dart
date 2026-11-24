import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../domain/models/app_settings.dart';
import '../../../presentation/adaptive_layout.dart';
import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider).asData?.value;
    if (settings == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final repository = ref.read(settingsRepositoryProvider);
    void save(AppSettings next) =>
        runUiAction(context, () => repository.save(next));
    return AdaptiveDetailsPage(
      title: 'Настройки',
      subtitle: 'ДЕМО · настройки хранятся только до закрытия приложения.',
      primary: [
        const SectionTitle('Устройство'),
        SurfaceCard(
          child: TextFormField(
            key: ValueKey(settings.deviceName),
            initialValue: settings.deviceName,
            maxLength: 32,
            decoration: const InputDecoration(
              labelText: 'Имя устройства',
              helperText: 'Нажмите «Готово», чтобы сохранить в демо',
            ),
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (value) {
              final name = value.trim();
              if (name.isEmpty) {
                showMessage(context, 'Введите имя устройства');
              } else {
                save(settings.copyWith(deviceName: name));
              }
            },
          ),
        ),
        const SectionTitle('Геолокация и передача'),
        SurfaceCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Определять местоположение'),
                subtitle: const Text('Демо-переключатель, GPS не подключён'),
                value: settings.locationEnabled,
                onChanged: (value) =>
                    save(settings.copyWith(locationEnabled: value)),
              ),
              const Divider(height: 1),
              SwitchListTile(
                title: const Text('Передавать координаты в mesh'),
                subtitle: const Text('Демо-переключатель, передачи нет'),
                value: settings.shareCoordinates,
                onChanged: settings.locationEnabled
                    ? (value) =>
                          save(settings.copyWith(shareCoordinates: value))
                    : null,
              ),
              const Divider(height: 1),
              ListTile(
                title: const Text('Интервал обновления'),
                subtitle: const Text('Для будущего адаптера'),
                trailing: DropdownButton<int>(
                  value: settings.updateSeconds,
                  items: const [
                    DropdownMenuItem(value: 10, child: Text('10 с')),
                    DropdownMenuItem(value: 30, child: Text('30 с')),
                    DropdownMenuItem(value: 60, child: Text('60 с')),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      save(settings.copyWith(updateSeconds: value));
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ],
      secondary: [
        const SectionTitle('Оформление'),
        SurfaceCard(
          padding: EdgeInsets.zero,
          child: RadioGroup<AppThemeMode>(
            groupValue: settings.themeMode,
            onChanged: (mode) {
              if (mode != null) save(settings.copyWith(themeMode: mode));
            },
            child: const Column(
              children: [
                RadioListTile(
                  value: AppThemeMode.system,
                  title: Text('Системная'),
                ),
                RadioListTile(
                  value: AppThemeMode.light,
                  title: Text('Светлая'),
                ),
                RadioListTile(value: AppThemeMode.dark, title: Text('Тёмная')),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
