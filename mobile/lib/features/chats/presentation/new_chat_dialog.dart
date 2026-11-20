import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';
import '../../../presentation/formatters.dart';
import '../../../app/app_dependencies.dart';
import '../../../app/app_routes.dart';
import '../../../domain/models/identity.dart';

Future<void> showNewChat(BuildContext context) async {
  final peer = await showDialog<Participant>(
    context: context,
    builder: (_) => const _NewChatDialog(),
  );
  if (peer != null && context.mounted) {
    await openChat(context, peer);
  }
}

class _NewChatDialog extends StatelessWidget {
  const _NewChatDialog();
  @override
  Widget build(BuildContext context) {
    final mesh = AppScope.of(context).mesh;
    return Dialog(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 440,
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Новый чат',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                'Выберите участника',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 18),
              for (final peer in mesh.state.participants)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    borderRadius: BorderRadius.circular(18),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      leading: PeerAvatar(peer: peer, radius: 20),
                      title: Text(
                        peer.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        mesh.state.running
                            ? reachabilityLabel(peer.reachability)
                            : 'Сеть выключена',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.pop(context, peer),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () async {
                    final id = await showDialog<NodeId>(
                      context: context,
                      builder: (_) => const _NodeIdDialog(),
                    );
                    if (id != null && context.mounted) {
                      Navigator.pop(context, mesh.participant(id));
                    }
                  },
                  child: const Text('Ввести NodeID'),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Отмена'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NodeIdDialog extends StatefulWidget {
  const _NodeIdDialog();
  @override
  State<_NodeIdDialog> createState() => _NodeIdDialogState();
}

class _NodeIdDialogState extends State<_NodeIdDialog> {
  final _text = TextEditingController();
  String? _error;
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      final id = NodeId(_text.text);
      if (id == AppScope.of(context).mesh.ownId) {
        throw const FormatException(
          'Это ваш NodeID. Укажите другого участника.',
        );
      }
      Navigator.pop(context, id);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('NodeID участника'),
    content: SizedBox(
      width: 380,
      child: TextField(
        controller: _text,
        autofocus: true,
        maxLines: 3,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: '64 символа в шестнадцатеричном виде',
          hintText: 'b4e9…a12f',
          errorText: _error,
          errorMaxLines: 3,
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Открыть чат')),
    ],
  );
}
