import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../presentation/adaptive_layout.dart';
import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';

class NetworkScreen extends ConsumerWidget {
  const NetworkScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(networkProvider).asData?.value;
    if (state == null) return const Center(child: CircularProgressIndicator());
    final repository = ref.read(networkRepositoryProvider);
    final profile = ref.watch(localProfileProvider);
    final discovered = state.discovered;
    return AdaptiveDetailsPage(
      title: 'Сеть',
      subtitle: 'Состояние локального узла и сетевого транспорта',
      primary: [
        const SectionTitle('Этот узел'),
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
          data: (value) => SurfaceCard(
            child: value == null
                ? const Text(
                    'Локальный профиль недоступен: Go Core не подключён.',
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        value.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      const Text('NodeID'),
                      SelectableText(value.id.value),
                    ],
                  ),
          ),
        ),
        SurfaceCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.hub_rounded),
                title: Text(
                  state.enabled
                      ? 'Mesh включён'
                      : state.available
                      ? 'Mesh выключен'
                      : 'Mesh недоступен',
                ),
                subtitle: Text(
                  state.available
                      ? 'Управление сетевым транспортом'
                      : 'Сетевой транспорт пока не подключён',
                ),
                value: state.enabled,
                onChanged: state.available
                    ? (value) => runUiAction(
                        context,
                        () => repository.setEnabled(value),
                      )
                    : null,
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.bluetooth_rounded),
                title: Text(
                  state.bluetoothEnabled
                      ? 'Bluetooth: включён'
                      : state.available
                      ? 'Bluetooth: выключен'
                      : 'Bluetooth: недоступен',
                ),
                subtitle: Text(
                  state.available
                      ? 'Управление Bluetooth'
                      : 'Управление радио пока не подключено',
                ),
                value: state.bluetoothEnabled,
                onChanged: state.available
                    ? (value) => runUiAction(
                        context,
                        () => repository.setBluetoothEnabled(value),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ],
      secondary: [
        const SectionTitle('Состояние подключения'),
        StatusBanner(
          icon: state.transportActive
              ? Icons.check_circle_outline
              : Icons.portable_wifi_off_rounded,
          text: state.transportActive
              ? 'Транспорт включён'
              : state.available
              ? 'Транспорт выключен'
              : 'Сеть недоступна: транспорт не реализован',
        ),
        SectionTitle('Обнаруженные участники · ${discovered.length}'),
        if (discovered.isEmpty)
          const SurfaceCard(child: Text('Обнаруженных участников нет.'))
        else
          for (final peer in discovered)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SurfaceCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: PeerAvatar(peer: peer),
                  title: Text(peer.title),
                  subtitle: Text(peer.id.short),
                ),
              ),
            ),
      ],
    );
  }
}
