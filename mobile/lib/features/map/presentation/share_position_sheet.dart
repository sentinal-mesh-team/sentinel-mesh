import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';
import '../../../presentation/formatters.dart';
import '../../../application/support.dart';
import '../../../app/app_dependencies.dart';
import '../../../domain/models/identity.dart';
import '../../../domain/models/location.dart';

Future<void> showSharePosition(
  BuildContext context, {
  Participant? onlyRecipient,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _SharePositionSheet(onlyRecipient: onlyRecipient),
);

class _SharePositionSheet extends StatefulWidget {
  const _SharePositionSheet({this.onlyRecipient});
  final Participant? onlyRecipient;
  @override
  State<_SharePositionSheet> createState() => _SharePositionSheetState();
}

class _SharePositionSheetState extends State<_SharePositionSheet> {
  final Set<NodeId> _selected = {};
  final _operationId = newMessageId();
  ShareMode _mode = ShareMode.once;
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AppScope.of(context).map.share(_selected, _mode, _operationId);
      if (!mounted) {
        return;
      }
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            _mode == ShareMode.once
                ? 'Местоположение добавлено в очередь выбранных чатов'
                : 'Передача позиции включена на 15 минут',
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Не удалось начать передачу. Проверьте геолокацию и сеть.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final peers = widget.onlyRecipient == null
        ? app.mesh.state.participants
        : [widget.onlyRecipient!];
    return ContentWidth(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          24,
          0,
          24,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ListenableBuilder(
          listenable: Listenable.merge([app.map, app.mesh]),
          builder: (context, _) {
            final canShare = app.map.location.canShare;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Поделиться позицией',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  'Кому передать · выбрано ${_selected.length} из ${peers.length}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                for (final peer in peers)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: _selected.contains(peer.id)
                          ? Theme.of(context).colorScheme.primaryContainer
                          : Theme.of(context).scaffoldBackgroundColor,
                      borderRadius: BorderRadius.circular(18),
                      clipBehavior: Clip.antiAlias,
                      child: CheckboxListTile(
                        value: _selected.contains(peer.id),
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(peer.title),
                        subtitle: Text(reachabilityLabel(peer.reachability)),
                        onChanged: _busy
                            ? null
                            : (value) => setState(() {
                                if (value == true) {
                                  _selected.add(peer.id);
                                } else {
                                  _selected.remove(peer.id);
                                }
                              }),
                      ),
                    ),
                  ),
                const SectionTitle('На сколько'),
                SegmentedButton<ShareMode>(
                  segments: const [
                    ButtonSegment(
                      value: ShareMode.once,
                      label: Text('Один раз'),
                    ),
                    ButtonSegment(
                      value: ShareMode.fifteenMinutes,
                      label: Text('15 минут'),
                    ),
                  ],
                  selected: {_mode},
                  onSelectionChanged: _busy
                      ? null
                      : (value) => setState(() => _mode = value.single),
                ),
                const SizedBox(height: 18),
                Text(
                  'В тестовой версии координаты не шифруются. Передача только выбранным участникам.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (!canShare) ...[
                  const SizedBox(height: 12),
                  const StatusBanner(
                    text: 'Для отправки нужен доступ к геолокации',
                    icon: Icons.location_off_outlined,
                  ),
                ],
                if (_mode == ShareMode.fifteenMinutes &&
                    !app.mesh.state.running) ...[
                  const SizedBox(height: 12),
                  const StatusBanner(
                    text: 'Включите сеть для непрерывной передачи',
                  ),
                ],
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed:
                      _busy ||
                          _selected.isEmpty ||
                          !canShare ||
                          (_mode == ShareMode.fifteenMinutes &&
                              !app.mesh.state.running)
                      ? null
                      : _submit,
                  child: Text(_busy ? 'Сохранение…' : 'Начать передачу'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => Navigator.pop(context),
                  child: const Text('Отмена'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
