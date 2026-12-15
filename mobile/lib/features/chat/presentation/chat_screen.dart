import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../domain/models/chat_message.dart';
import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';

/// Direct dialogue with one neighbour or saved offline participant. The
/// history comes from Go storage; polling runs only while this screen
/// listens and stops on dispose.
final class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.nodeId});

  final String nodeId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

final class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _input = TextEditingController();
  final _older = <ChatMessage>[];
  bool _busy = false;
  bool _hasMore = true;
  Object? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _loadOlder(int beforeSeq) async {
    if (_busy || !_hasMore) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repository = ref.read(chatRepositoryProvider);
      final page = await repository.history(
        widget.nodeId,
        beforeSeq: beforeSeq,
        limit: 50,
      );
      setState(() {
        _older.insertAll(0, page.messages);
        _hasMore = page.nextBeforeSeq != null;
      });
    } on Object catch (error) {
      setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final text = _input.text;
    if (_busy || text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repository = ref.read(chatRepositoryProvider);
      await repository.send(widget.nodeId, text);
      _input.clear();
      // The saved-dialogue list on the network screen updates without any
      // application restart.
      ref.invalidate(savedChatConversationsProvider);
    } on Object catch (error) {
      setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retry(ChatMessage message) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repository = ref.read(chatRepositoryProvider);
      await repository.retry(widget.nodeId, message.messageId);
      ref.invalidate(savedChatConversationsProvider);
    } on Object catch (error) {
      setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dialog = ref.watch(chatDialogProvider(widget.nodeId));
    final combined = <int, ChatMessage>{
      for (final message in dialog.value ?? const <ChatMessage>[])
        message.seq: message,
      for (final message in _older) message.seq: message,
    };
    final messages = combined.values.toList()
      ..sort((a, b) => a.seq.compareTo(b.seq));
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: () => context.go('/network')),
        title: const Text('Диалог'),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_error != null) SurfaceCard(child: Text('Ошибка: $_error')),
            Expanded(
              child: dialog.isLoading && messages.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : dialog.hasError && messages.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('История недоступна: ${dialog.error}'),
                          TextButton(
                            onPressed: () => ref.invalidate(
                              chatDialogProvider(widget.nodeId),
                            ),
                            child: const Text('Повторить'),
                          ),
                        ],
                      ),
                    )
                  : messages.isEmpty
                  ? const Center(child: Text('Сообщений пока нет.'))
                  : _buildList(context, messages, dialog),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      enabled: !_busy,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 4096,
                      decoration: const InputDecoration(
                        hintText: 'Текст сообщения',
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _busy ? null : _send,
                    icon: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    List<ChatMessage> messages,
    AsyncValue<List<ChatMessage>> dialog,
  ) {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      itemCount: messages.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          if (_hasMore && messages.isNotEmpty) {
            return TextButton(
              onPressed: _busy ? null : () => _loadOlder(messages.first.seq),
              child: const Text('Показать более ранние сообщения'),
            );
          }
          return const SizedBox(height: 4);
        }
        return _MessageTile(
          message: messages[index - 1],
          busy: _busy,
          onRetry: () => _retry(messages[index - 1]),
        );
      },
    );
  }
}

final class _MessageTile extends StatelessWidget {
  const _MessageTile({
    required this.message,
    required this.busy,
    required this.onRetry,
  });

  final ChatMessage message;
  final bool busy;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final incoming = message.isIncoming;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Align(
        alignment: incoming ? Alignment.centerLeft : Alignment.centerRight,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.78,
          ),
          child: SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(message.text),
                const SizedBox(height: 4),
                if (!incoming)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        message.status.label,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (message.status == ChatMessageStatus.unconfirmed) ...[
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: busy ? null : onRetry,
                          child: const Text('Повторить'),
                        ),
                      ],
                    ],
                  ),
                if (message.attemptError != null)
                  Text(
                    'Причина: ${message.attemptError}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
