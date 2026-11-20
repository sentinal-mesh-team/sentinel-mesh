import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';
import '../../../presentation/formatters.dart';
import '../../../application/chats_controller.dart';
import '../../../app/app_dependencies.dart';
import '../../../domain/models/identity.dart';
import '../../map/presentation/share_position_sheet.dart';
import 'message_bubble.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.participant});
  final Participant participant;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  TimelineController? _model;
  final _text = TextEditingController();
  final _scroll = ScrollController();
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_model != null) {
      return;
    }
    final chats = AppScope.of(context).chats;
    _text.text = chats.draft(widget.participant.id);
    _model = TimelineController(widget.participant, chats);
    _text.addListener(() => chats.saveDraft(widget.participant.id, _text.text));
  }

  @override
  void dispose() {
    _model?.dispose();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final submitted = _text.text;
    if (await _model!.send(submitted) && mounted) {
      if (_text.text == submitted) {
        _text.clear();
      }
      if (_scroll.hasClients) {
        _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.participant.title),
            Text(
              widget.participant.id.short,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      body: ContentWidth(
        child: SafeArea(
          top: false,
          child: ListenableBuilder(
            listenable: _model!,
            builder: (context, _) {
              final model = _model!;
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: ListenableBuilder(
                      listenable: app.mesh,
                      builder: (_, _) {
                        final direct =
                            app.mesh.state.running &&
                            widget.participant.reachability ==
                                Reachability.direct;
                        return StatusBanner(
                          text: direct
                              ? 'Прямое соединение · учебная сеть'
                              : 'Нет прямого соединения · сообщения остаются в очереди',
                          icon: direct
                              ? Icons.hub_outlined
                              : Icons.cloud_off_outlined,
                        );
                      },
                    ),
                  ),
                  Expanded(
                    child: model.loading
                        ? const Center(child: CircularProgressIndicator())
                        : model.messages.isEmpty
                        ? const EmptyState(
                            icon: Icons.waving_hand_outlined,
                            title: 'Начало переписки',
                            description:
                                'Отправьте первое сообщение этому участнику.',
                          )
                        : ListView.builder(
                            controller: _scroll,
                            reverse: true,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 8,
                            ),
                            itemCount: model.messages.length,
                            itemBuilder: (context, reverseIndex) {
                              final index =
                                  model.messages.length - 1 - reverseIndex;
                              final message = model.messages[index];
                              final date = dayLabel(
                                message.createdAt,
                                app.chats.now(),
                              );
                              final startsDay =
                                  index == 0 ||
                                  dayLabel(
                                        model.messages[index - 1].createdAt,
                                        app.chats.now(),
                                      ) !=
                                      date;
                              return Column(
                                children: [
                                  if (startsDay)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        top: 12,
                                        bottom: 18,
                                      ),
                                      child: Text(
                                        date,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodySmall,
                                      ),
                                    ),
                                  MessageBubble(
                                    message: message,
                                    now: app.chats.now(),
                                  ),
                                ],
                              );
                            },
                          ),
                  ),
                  if (model.error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text(
                        model.error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          IconButton(
                            tooltip: 'Отправить местоположение',
                            icon: const Icon(Icons.add_rounded),
                            onPressed: () => showSharePosition(
                              context,
                              onlyRecipient: widget.participant,
                            ),
                          ),
                          Expanded(
                            child: TextField(
                              key: const ValueKey('message-input'),
                              controller: _text,
                              enabled: !model.sending,
                              minLines: 1,
                              maxLines: 4,
                              maxLength: 4000,
                              textCapitalization: TextCapitalization.sentences,
                              decoration: const InputDecoration(
                                hintText: 'Сообщение…',
                                counterText: '',
                                filled: false,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                              ),
                              onSubmitted: (_) => _send(),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(4),
                            child: ValueListenableBuilder(
                              valueListenable: _text,
                              builder: (context, value, _) => IconButton.filled(
                                tooltip: 'Отправить сообщение',
                                onPressed:
                                    value.text.trim().isEmpty || model.sending
                                    ? null
                                    : _send,
                                style: IconButton.styleFrom(
                                  backgroundColor: const Color(0xFF6546FF),
                                  foregroundColor: Colors.white,
                                ),
                                icon: model.sending
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.send_rounded),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
