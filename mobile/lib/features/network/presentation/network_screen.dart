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
    final discovered = state.connected ? state.discovered : const [];
    return AdaptiveDetailsPage(
      title: 'Сеть',
      subtitle: 'Демо-управление. Bluetooth и Go Engine пока не подключены.',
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
                    'Локальный профиль недоступен: Go Core не подключён в этом демо-запуске.',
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
                title: Text(state.enabled ? 'Mesh включён' : 'Mesh выключен'),
                subtitle: Text(
                  state.connected
                      ? 'Демо-подключение активно'
                      : 'Демо-подключение остановлено',
                ),
                value: state.enabled,
                onChanged: (value) =>
                    runUiAction(context, () => repository.setEnabled(value)),
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.bluetooth_rounded),
                title: Text(
                  state.bluetoothEnabled
                      ? 'Bluetooth: включён (демо)'
                      : 'Bluetooth: выключен (демо)',
                ),
                subtitle: const Text('Системное радио не переключается'),
                value: state.bluetoothEnabled,
                onChanged: (value) => runUiAction(
                  context,
                  () => repository.setBluetoothEnabled(value),
                ),
              ),
            ],
          ),
        ),
      ],
      secondary: [
        const SectionTitle('Состояние подключения'),
        StatusBanner(
          icon: state.connected
              ? Icons.check_circle_outline
              : Icons.portable_wifi_off_rounded,
          text: state.connected
              ? 'ДЕМО · сеть запущена, участники обнаружены'
              : state.enabled
              ? 'ДЕМО · ожидается Bluetooth'
              : 'ДЕМО · сеть остановлена',
        ),
        SectionTitle('Обнаруженные участники · ${discovered.length}'),
        if (discovered.isEmpty)
          const SurfaceCard(
            child: Text(
              'Включите демо-сеть и Bluetooth для просмотра участников.',
            ),
          )
        else
          for (final peer in discovered)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SurfaceCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: PeerAvatar(peer: peer),
                  title: Text(peer.title),
                  subtitle: Text('ДЕМО · ${peer.id.short}'),
                ),
              ),
            ),
      ],
    );
  }
}
