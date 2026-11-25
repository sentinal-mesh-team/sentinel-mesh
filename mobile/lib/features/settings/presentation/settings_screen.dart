import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../../app/providers.dart';
import '../../../domain/models/app_settings.dart';
import '../../../domain/models/local_profile.dart';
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
    final profile = ref.watch(localProfileProvider);
    void save(AppSettings next) =>
        runUiAction(context, () => repository.save(next));
    return AdaptiveDetailsPage(
      title: 'Настройки',
      subtitle:
          'Профиль хранится в SQLite через Go Core. Остальные настройки — демо.',
      primary: [
        const SectionTitle('Локальный профиль'),
        profile.when(
          loading: () => const SurfaceCard(
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Не удалось загрузить локальный профиль'),
                TextButton(
                  onPressed: () => ref.invalidate(localProfileProvider),
                  child: const Text('Повторить'),
                ),
              ],
            ),
          ),
          data: (value) {
            if (value == null) {
              return const SurfaceCard(
                child: Text(
                  'Локальный профиль недоступен: Go Core не подключён в этом демо-запуске.',
                ),
              );
            }
            return _LocalProfileEditor(profile: value);
          },
        ),
        const SectionTitle('Геолокация и передача'),
        SurfaceCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Определять местоположение'),
                subtitle: const Text(
                  'Управляет запросом координат; настройка не сохраняется',
                ),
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

class _LocalProfileEditor extends ConsumerStatefulWidget {
  const _LocalProfileEditor({required this.profile});
  final LocalProfile profile;

  @override
  ConsumerState<_LocalProfileEditor> createState() =>
      _LocalProfileEditorState();
}

class _LocalProfileEditorState extends ConsumerState<_LocalProfileEditor> {
  late final TextEditingController _name = TextEditingController(
    text: widget.profile.name,
  );
  bool _saving = false;

  @override
  void didUpdateWidget(covariant _LocalProfileEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile.name != widget.profile.name) {
      _name.text = widget.profile.name;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final value = _name.text.trim();
    if (value.isEmpty) {
      showMessage(context, 'Введите имя устройства');
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(localProfileRepositoryProvider)!.updateName(value);
      ref.invalidate(localProfileProvider);
      if (mounted) showMessage(context, 'Имя сохранено');
    } catch (_) {
      if (mounted) showMessage(context, 'Не удалось сохранить имя');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextFormField(
          controller: _name,
          maxLength: 32,
          decoration: const InputDecoration(labelText: 'Имя устройства'),
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _save(),
        ),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: const Icon(Icons.save_outlined),
          label: const Text('Сохранить имя'),
        ),
        const SizedBox(height: 12),
        const Text('NodeID'),
        SelectableText(widget.profile.id.value),
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(
              ClipboardData(text: widget.profile.id.value),
            );
            if (context.mounted) showMessage(context, 'NodeID скопирован');
          },
          icon: const Icon(Icons.copy_rounded),
          label: const Text('Копировать NodeID'),
        ),
      ],
    ),
  );
}
