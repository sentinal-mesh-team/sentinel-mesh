import 'dart:async';
import '../domain/models/chat.dart';
import '../domain/models/identity.dart';
import '../domain/repositories/chat_repository.dart';
import 'support.dart';

enum ChatsPreview { normal, empty, loading, error }

final class ChatsController extends ViewModel {
  ChatsController(this.repository, this.now) {
    reload();
  }
  final ChatRepository repository;
  final DateTime Function() now;
  StreamSubscription<List<ChatThread>>? _subscription;
  List<ChatThread> _threads = const [];
  final Map<NodeId, String> _drafts = {};
  bool loading = true;
  String? error;
  ChatsPreview preview = ChatsPreview.normal;
  List<ChatThread> get threads => preview == ChatsPreview.empty ? [] : _threads;

  void setPreview(ChatsPreview value) {
    preview = value;
    changed();
  }

  void reload() {
    unawaited(_subscription?.cancel());
    loading = true;
    error = null;
    preview = ChatsPreview.normal;
    changed();
    _subscription = repository.watchThreads().listen(
      (value) {
        _threads = value;
        loading = false;
        error = null;
        changed();
      },
      onError: (Object _) {
        loading = false;
        error = 'Не удалось загрузить чаты';
        changed();
      },
    );
  }

  String draft(NodeId peer) => _drafts[peer] ?? '';
  void saveDraft(NodeId peer, String value) => _drafts[peer] = value;
  Future<void> open(Participant peer) async {
    await repository.openThread(peer);
    await repository.markRead(peer.id);
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}

final class TimelineController extends ViewModel {
  TimelineController(this.peer, this.chats) {
    _subscription = chats.repository
        .watchMessages(peer.id)
        .listen(
          (value) {
            messages = value;
            loading = false;
            changed();
          },
          onError: (Object _) {
            loading = false;
            error = 'Не удалось загрузить переписку';
            changed();
          },
        );
  }
  final Participant peer;
  final ChatsController chats;
  late final StreamSubscription<List<ChatMessage>> _subscription;
  List<ChatMessage> messages = const [];
  bool loading = true;
  bool sending = false;
  String? error;
  String? _pendingId;
  String? _pendingText;

  Future<bool> send(String text) async {
    if (sending || text.trim().isEmpty) {
      return false;
    }
    sending = true;
    error = null;
    // A failed persistence attempt reuses its id, so retry is idempotent.
    if (_pendingText != text || _pendingId == null) {
      _pendingText = text;
      _pendingId = newMessageId();
    }
    changed();
    try {
      await chats.repository.enqueue(
        ChatMessage(
          id: _pendingId!,
          peerId: peer.id,
          outgoing: true,
          createdAt: chats.now(),
          status: DeliveryStatus.queued,
          text: text.trim(),
        ),
      );
      chats.saveDraft(peer.id, '');
      _pendingId = null;
      _pendingText = null;
      return true;
    } catch (_) {
      chats.saveDraft(peer.id, text);
      error = 'Не удалось сохранить сообщение. Черновик сохранён.';
      return false;
    } finally {
      sending = false;
      changed();
    }
  }

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }
}
