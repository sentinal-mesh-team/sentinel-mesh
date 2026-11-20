import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';
import '../../../app/app_dependencies.dart';
import '../../../application/chats_controller.dart';
import '../../../domain/models/location.dart';
import '../../../domain/models/network.dart';

Future<void> showPreferences(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _PreferencesSheet(),
    );

class _PreferencesSheet extends StatelessWidget {
  const _PreferencesSheet();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final preview = app.preview;
    return ContentWidth(
      child: ListenableBuilder(
        listenable: Listenable.merge([
          app.themeMode,
          app.chats,
          app.mesh,
          app.map,
        ]),
        builder: (context, _) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Оформление',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(value: ThemeMode.light, label: Text('Светлая')),
                  ButtonSegment(value: ThemeMode.dark, label: Text('Тёмная')),
                  ButtonSegment(
                    value: ThemeMode.system,
                    label: Text('Система'),
                  ),
                ],
                selected: {app.themeMode.value},
                onSelectionChanged: (value) =>
                    app.themeMode.value = value.single,
              ),
              if (preview != null) ...[
                const SectionTitle('Предпросмотр состояний MVP'),
                Text(
                  'Демонстрационные данные хранятся в памяти. Эти переключатели позволяют проверить все состояния альбома.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 18),
                DropdownButtonFormField<ChatsPreview>(
                  initialValue: app.chats.preview,
                  decoration: const InputDecoration(labelText: 'Список чатов'),
                  isExpanded: true,
                  items: const [
                    DropdownMenuItem(
                      value: ChatsPreview.normal,
                      child: Text('Чаты с сообщениями'),
                    ),
                    DropdownMenuItem(
                      value: ChatsPreview.empty,
                      child: Text('Пустой список'),
                    ),
                    DropdownMenuItem(
                      value: ChatsPreview.loading,
                      child: Text('Загрузка'),
                    ),
                    DropdownMenuItem(
                      value: ChatsPreview.error,
                      child: Text('Ошибка'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      app.chats.setPreview(value);
                    }
                  },
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<RadioStatus>(
                  initialValue: app.mesh.state.radio,
                  decoration: const InputDecoration(
                    labelText: 'Состояние радио',
                  ),
                  isExpanded: true,
                  items: const [
                    DropdownMenuItem(
                      value: RadioStatus.ready,
                      child: Text('Радио доступно'),
                    ),
                    DropdownMenuItem(
                      value: RadioStatus.permissionDenied,
                      child: Text('Нет разрешения'),
                    ),
                    DropdownMenuItem(
                      value: RadioStatus.bluetoothOff,
                      child: Text('Bluetooth выключен'),
                    ),
                    DropdownMenuItem(
                      value: RadioStatus.unsupported,
                      child: Text('Устройство не поддерживается'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      preview.mesh.setRadio(value);
                    }
                  },
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<LocationAccess>(
                  initialValue: app.map.location.access,
                  decoration: const InputDecoration(labelText: 'Геолокация'),
                  isExpanded: true,
                  items: const [
                    DropdownMenuItem(
                      value: LocationAccess.allowed,
                      child: Text('Точная позиция'),
                    ),
                    DropdownMenuItem(
                      value: LocationAccess.approximate,
                      child: Text('Приблизительная позиция'),
                    ),
                    DropdownMenuItem(
                      value: LocationAccess.denied,
                      child: Text('Нет разрешения GPS'),
                    ),
                    DropdownMenuItem(
                      value: LocationAccess.disabled,
                      child: Text('Геолокация выключена'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      preview.location.setAccess(value);
                    }
                  },
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Учебная подложка карты'),
                  value: app.map.source.kind != MapSourceKind.none,
                  onChanged: preview.map.setDemoAvailable,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Уведомления разрешены'),
                  value: app.mesh.state.notificationsAllowed,
                  onChanged: preview.mesh.setNotifications,
                ),
                OutlinedButton(
                  onPressed: () {
                    preview.chats.failNextWrite = true;
                    showMessage(
                      context,
                      'Следующая отправка завершится ошибкой записи. Черновик останется.',
                    );
                  },
                  child: const Text('Проверить ошибку отправки'),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () {
                    preview.chats.acknowledgePending();
                    showMessage(
                      context,
                      'Смоделировано подтверждение доставки',
                    );
                  },
                  child: const Text('Смоделировать ACK'),
                ),
              ],
              const SizedBox(height: 18),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Готово'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
