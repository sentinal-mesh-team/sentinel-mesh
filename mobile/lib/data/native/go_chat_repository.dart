import 'dart:convert';

import '../../core/chat_bridge.dart';
import '../../core/chat_ffi_models.dart';
import '../../domain/models/chat_conversation.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/repositories/chat_repository.dart';

/// Production chat repository over the Go C ABI. JSON rows are converted to
/// domain models; the FFI bridge owns memory and code translation.
final class GoChatRepository implements ChatRepository {
  GoChatRepository(this._api);

  final ChatApi _api;

  Map<String, dynamic> _json(String payload) =>
      jsonDecode(payload) as Map<String, dynamic>;

  @override
  Future<ChatMessage> send(String peerNodeId, String text) async {
    final row = ChatMessageJson.fromJson(_json(_api.send(peerNodeId, text)));
    return _message(row);
  }

  @override
  Future<ChatMessage> retry(String peerNodeId, String messageId) async {
    final row = ChatMessageJson.fromJson(
      _json(_api.retry(peerNodeId, messageId)),
    );
    return _message(row);
  }

  @override
  Future<ChatHistoryPage> history(
    String peerNodeId, {
    int beforeSeq = 0,
    int limit = 50,
  }) async {
    final page = _api.history(peerNodeId, beforeSeq: beforeSeq, limit: limit);
    return ChatHistoryPage(
      messages: [for (final row in page.messages) _message(row)],
      nextBeforeSeq: page.nextBeforeSeq,
    );
  }

  @override
  Future<ChatConversationPage> conversations({
    int beforeSeq = 0,
    int limit = 50,
  }) async {
    final page = _api.conversations(beforeSeq: beforeSeq, limit: limit);
    return ChatConversationPage(
      conversations: [
        for (final conversation in page.conversations)
          ChatConversation(
            peerNodeId: conversation.peerNodeId,
            lastSeq: conversation.lastSeq,
            lastMessage: _message(conversation.lastMessage),
          ),
      ],
      nextBeforeSeq: page.nextBeforeSeq,
    );
  }

  ChatMessage _message(ChatMessageJson row) {
    final isIncoming = row.status == ChatMessageStatus.received.name;
    return ChatMessage(
      seq: row.seq,
      messageId: row.messageId,
      originNodeId: row.originNodeId,
      destinationNodeId: row.destinationNodeId,
      text: row.text,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row.createdAtUnixMs,
        isUtc: true,
      ),
      storedAt: DateTime.fromMillisecondsSinceEpoch(
        row.storedAtUnixMs,
        isUtc: true,
      ),
      lastAttemptAt: row.lastAttemptAtUnixMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              row.lastAttemptAtUnixMs!,
              isUtc: true,
            ),
      direction: isIncoming ? ChatDirection.incoming : ChatDirection.outgoing,
      status: ChatMessageStatus.fromName(row.status),
      lastError: row.lastError,
    );
  }
}
