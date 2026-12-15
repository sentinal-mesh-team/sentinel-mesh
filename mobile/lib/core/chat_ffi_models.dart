import 'dart:convert';

/// JSON row returned by the Go chat ABI. `direction` is not part of the
/// wire JSON: an incoming message is the one stored with `received`.
final class ChatMessageJson {
  ChatMessageJson.fromJson(Map<String, dynamic> json)
    : seq = json['seq'] as int,
      messageId = json['messageId'] as String,
      originNodeId = json['originNodeId'] as String,
      destinationNodeId = json['destinationNodeId'] as String,
      text = json['text'] as String,
      createdAtUnixMs = json['createdAtUnixMs'] as int,
      storedAtUnixMs = json['storedAtUnixMs'] as int,
      lastAttemptAtUnixMs = json['lastAttemptAtUnixMs'] as int?,
      status = json['status'] as String,
      lastError = json['lastError'] as String?;

  final int seq;
  final String messageId;
  final String originNodeId;
  final String destinationNodeId;
  final String text;
  final int createdAtUnixMs;
  final int storedAtUnixMs;
  final int? lastAttemptAtUnixMs;
  final String status;
  final String? lastError;

  Map<String, dynamic> toJson() => {
    'seq': seq,
    'messageId': messageId,
    'originNodeId': originNodeId,
    'destinationNodeId': destinationNodeId,
    'text': text,
    'createdAtUnixMs': createdAtUnixMs,
    'storedAtUnixMs': storedAtUnixMs,
    'lastAttemptAtUnixMs': lastAttemptAtUnixMs,
    'status': status,
    'lastError': lastError,
  };

  String encode() => jsonEncode(toJson());
}

/// Page of the dialogue history: messages in ascending seq order and the
/// cursor of the previous page when earlier messages exist.
final class ChatMessagesJson {
  ChatMessagesJson.fromJson(Map<String, dynamic> json)
    : messages = [
        for (final item in json['messages'] as List<dynamic>)
          ChatMessageJson.fromJson(item as Map<String, dynamic>),
      ],
      nextBeforeSeq = json['nextBeforeSeq'] as int?;

  final List<ChatMessageJson> messages;
  final int? nextBeforeSeq;
}

/// One dialogue reference with its newest message.
final class ChatConversationsJson {
  ChatConversationsJson.fromJson(Map<String, dynamic> json)
    : conversations = [
        for (final item in json['conversations'] as List<dynamic>)
          ChatConversationJson.fromJson(item as Map<String, dynamic>),
      ],
      nextBeforeSeq = json['nextBeforeSeq'] as int?;

  final List<ChatConversationJson> conversations;
  final int? nextBeforeSeq;
}

final class ChatConversationJson {
  ChatConversationJson.fromJson(Map<String, dynamic> json)
    : peerNodeId = json['peerNodeId'] as String,
      lastSeq = json['lastSeq'] as int,
      lastMessage = ChatMessageJson.fromJson(
        json['lastMessage'] as Map<String, dynamic>,
      );

  final String peerNodeId;
  final int lastSeq;
  final ChatMessageJson lastMessage;
}
