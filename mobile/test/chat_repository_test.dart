import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/chat_bridge.dart';
import 'package:mobile/core/chat_ffi_models.dart';
import 'package:mobile/data/native/go_chat_repository.dart';
import 'package:mobile/domain/models/chat_message.dart';

/// JSON fixture of one stored row as produced by the Go ABI.
Map<String, dynamic> _row({
  int seq = 1,
  String? messageId,
  String status = 'pending',
  String text = 'привет, сосед!',
  String? lastError,
  int? lastAttemptAtUnixMs = 1700000000000,
}) => {
  'seq': seq,
  'messageId': messageId ?? 'aa' * 16,
  'originNodeId': '11' * 32,
  'destinationNodeId': '22' * 32,
  'text': text,
  'createdAtUnixMs': 1700000000000,
  'storedAtUnixMs': 1700000000001,
  'lastAttemptAtUnixMs': lastAttemptAtUnixMs,
  'status': status,
  'lastError': lastError,
};

final class _FakeChatApi implements ChatApi {
  _FakeChatApi({this.sendPayload = '{}', this.retryCode});

  String sendPayload;
  int? retryCode;
  int sends = 0;
  int retries = 0;
  String? lastSendPeer;
  String? lastSendText;
  String? lastRetryMessageId;

  @override
  String send(String peerNodeId, String text) {
    sends++;
    lastSendPeer = peerNodeId;
    lastSendText = text;
    return sendPayload;
  }

  @override
  String retry(String peerNodeId, String messageId) {
    retries++;
    lastRetryMessageId = messageId;
    if (retryCode != null) throw ChatFfiException('ChatRetry', retryCode!);
    return jsonEncode(_row(status: 'delivered'));
  }

  @override
  ChatMessagesJson history(
    String peerNodeId, {
    required int beforeSeq,
    required int limit,
  }) {
    throw UnimplementedError('covered by bridge tests');
  }

  @override
  ChatConversationsJson conversations({
    required int beforeSeq,
    required int limit,
  }) {
    throw UnimplementedError('covered by bridge tests');
  }
}

void main() {
  test(
    'send отражает сохранённое состояние Go без заявки о доставке',
    () async {
      final api = _FakeChatApi(
        sendPayload: jsonEncode(
          _row(status: 'unconfirmed', lastError: 'сосед недоступен'),
        ),
      );
      final repository = GoChatRepository(api);
      final message = await repository.send('22' * 32, 'текст');
      expect(api.sends, 1);
      expect(api.lastSendPeer, '22' * 32);
      expect(api.lastSendText, 'текст');
      expect(message.status, ChatMessageStatus.unconfirmed);
      expect(message.direction, ChatDirection.outgoing);
      expect(message.attemptError, 'сосед недоступен');
    },
  );

  test(
    'pending incoming row читается как входящее без причины попытки',
    () async {
      final api = _FakeChatApi(
        sendPayload: jsonEncode(
          _row(status: 'received', lastAttemptAtUnixMs: null),
        ),
      );
      final repository = GoChatRepository(api);
      final message = await repository.send('22' * 32, 'входящее');
      expect(message.isIncoming, isTrue);
      expect(message.lastAttemptAt, isNull);
      expect(message.attemptError, isNull);
    },
  );

  test('retry пробрасует код ABI и передаёт идентификатор сообщения', () {
    final api = _FakeChatApi(retryCode: ChatFfi.notFound);
    final repository = GoChatRepository(api);
    expect(
      () => repository.retry('22' * 32, 'bb' * 16),
      throwsA(
        isA<ChatFfiException>().having(
          (error) => error.code,
          'code',
          ChatFfi.notFound,
        ),
      ),
    );
    expect(api.retries, 1);
    expect(api.lastRetryMessageId, 'bb' * 16);
  });
}
