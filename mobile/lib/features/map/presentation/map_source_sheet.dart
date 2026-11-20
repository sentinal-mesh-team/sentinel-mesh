import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';
import '../../../app/app_dependencies.dart';

Future<void> showMapSource(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (context) => ContentWidth(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Карта района',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 12),
          const Text(
            'Файл района нужно подготовить заранее. Картографическая основа не передаётся по mesh.',
          ),
          const SizedBox(height: 16),
          const StatusBanner(
            icon: Icons.info_outline,
            text:
                'Сейчас доступна учебная схема. Она не подходит для навигации.',
          ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            icon: const Icon(Icons.folder_open_outlined),
            onPressed: () async {
              try {
                final result = await AppScope.of(
                  context,
                ).map.mapRepository.importPackage();
                if (result != null && context.mounted) {
                  Navigator.pop(context);
                }
              } on UnsupportedError {
                if (context.mounted) {
                  showMessage(
                    context,
                    'Импорт файлов будет доступен после подключения картографического модуля.',
                  );
                }
              } catch (_) {
                if (context.mounted) {
                  showMessage(context, 'Не удалось открыть файл карты');
                }
              }
            },
            label: const Text('Выбрать файл карты'),
          ),
          if (AppScope.of(context).preview != null) ...[
            const SizedBox(height: 10),
            FilledButton(
              onPressed: () {
                AppScope.of(context).preview!.map.setDemoAvailable(true);
                Navigator.pop(context);
              },
              child: const Text('Открыть учебную схему'),
            ),
            TextButton(
              onPressed: () {
                AppScope.of(context).preview!.map.setDemoAvailable(false);
                Navigator.pop(context);
              },
              child: const Text('Убрать подложку'),
            ),
          ],
        ],
      ),
    ),
  ),
);
