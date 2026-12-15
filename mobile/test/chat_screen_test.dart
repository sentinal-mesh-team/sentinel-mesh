import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/app/providers.dart';
import 'package:mobile/domain/models/chat_conversation.dart';
import 'package:mobile/domain/models/chat_message.dart';
import 'package:mobile/domain/repositories/chat_repository.dart';
import 'package:mobile/features/chat/presentation/chat_screen.dart';
import 'package:mobile/presentation/material.dart';

final class _FakeChatRepository implements ChatRepository {
  _FakeChatRepository(this._rows);

  final List<ChatMessage> _rows;
  final sends = <(String, String)>[];
  final retries = <(String, String)>[];
  int historyCalls = 0;

  /// When set, history calls resolve only after the completer completes.
  Completer<List<ChatMessage>>? historyHold;

  @override
  Future<ChatMessage> send(String peerNodeId, String text) async {
    sends.add((peerNodeId, text));
    return ChatMessage(
      seq: _rows.length + 100,
      messageId: 'cc' * 16,
      originNodeId: '11' * 32,
      destinationNodeId: peerNodeId,
      text: text,
      createdAt: DateTime.utc(2026),
      storedAt: DateTime.utc(2026),
      lastAttemptAt: DateTime.utc(2026),
      direction: ChatDirection.outgoing,
      status: ChatMessageStatus.pending,
    );
  }

  @override
  Future<ChatMessage> retry(String peerNodeId, String messageId) async {
    retries.add((peerNodeId, messageId));
    return _rows.single;
  }

  @override
  Future<ChatHistoryPage> history(
    String peerNodeId, {
    int beforeSeq = 0,
    int limit = 50,
  }) async {
    historyCalls++;
    final hold = historyHold;
    if (hold != null) {
      return hold.future.then(
        (messages) => ChatHistoryPage(messages: messages),
      );
    }
    return ChatHistoryPage(messages: _rows);
  }

  @override
  Future<ChatConversationPage> conversations({
    int beforeSeq = 0,
    int limit = 50,
  }) async {
    return ChatConversationPage(conversations: const []);
  }
}

/// A repository whose saved-dialogue list grows after the first send.
final class _GrowingChatRepository implements ChatRepository {
  int conversationsCalls = 0;
  final sent = <String>[];

  @override
  Future<ChatMessage> send(String peerNodeId, String text) async {
    sent.add(text);
    return ChatMessage(
      seq: 1,
      messageId: 'cc' * 16,
      originNodeId: '11' * 32,
      destinationNodeId: peerNodeId,
      text: text,
      createdAt: DateTime.utc(2026),
      storedAt: DateTime.utc(2026),
      lastAttemptAt: DateTime.utc(2026),
      direction: ChatDirection.outgoing,
      status: ChatMessageStatus.pending,
    );
  }

  @override
  Future<ChatMessage> retry(String peerNodeId, String messageId) async {
    throw UnimplementedError();
  }

  @override
  Future<ChatHistoryPage> history(
    String peerNodeId, {
    int beforeSeq = 0,
    int limit = 50,
  }) async {
    return ChatHistoryPage(messages: const []);
  }

  @override
  Future<ChatConversationPage> conversations({
    int beforeSeq = 0,
    int limit = 50,
  }) async {
    conversationsCalls++;
    if (sent.isEmpty) {
      return ChatConversationPage(conversations: const []);
    }
    return ChatConversationPage(
      conversations: [
        ChatConversation(
          peerNodeId: _peerId,
          lastSeq: 1,
          lastMessage: ChatMessage(
            seq: 1,
            messageId: 'cc' * 16,
            originNodeId: '11' * 32,
            destinationNodeId: _peerId,
            text: sent.single,
            createdAt: DateTime.utc(2026),
            storedAt: DateTime.utc(2026),
            lastAttemptAt: DateTime.utc(2026),
            direction: ChatDirection.outgoing,
            status: ChatMessageStatus.pending,
          ),
        ),
      ],
    );
  }
}

final String _peerId = '22' * 32;

ChatMessage _message({
  required int seq,
  required String text,
  required ChatMessageStatus status,
  ChatDirection direction = ChatDirection.outgoing,
  String? lastError,
  String? messageId,
}) => ChatMessage(
  seq: seq,
  messageId: messageId ?? _hexId(seq),
  originNodeId: '11' * 32,
  destinationNodeId: _peerId,
  text: text,
  createdAt: DateTime.utc(2026),
  storedAt: DateTime.utc(2026),
  lastAttemptAt: direction == ChatDirection.incoming
      ? null
      : DateTime.utc(2026),
  direction: direction,
  status: status,
  lastError: lastError,
);

Future<void> _pump(WidgetTester tester, List<ChatMessage> messages) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        chatRepositoryProvider.overrideWithValue(_FakeChatRepository(messages)),
      ],
      child: MaterialApp(home: ChatScreen(nodeId: _peerId)),
    ),
  );
  // One poll cycle of the dialogue provider.
  await tester.pump(const Duration(milliseconds: 600));
}

void main() {
  testWidgets('экран показывает историю и честные статусы', (tester) async {
    await _pump(tester, [
      _message(
        seq: 1,
        text: 'привет',
        status: ChatMessageStatus.received,
        direction: ChatDirection.incoming,
      ),
      _message(seq: 2, text: 'ждёт', status: ChatMessageStatus.pending),
      _message(
        seq: 3,
        text: 'не дошло',
        status: ChatMessageStatus.unconfirmed,
        lastError: 'сосед недоступен',
      ),
      _message(seq: 4, text: 'дошло', status: ChatMessageStatus.delivered),
    ]);

    expect(find.text('привет'), findsOneWidget);
    expect(find.text('Ожидает подтверждения'), findsOneWidget);
    expect(find.text('Доставка не подтверждена'), findsOneWidget);
    expect(find.text('Повторить'), findsOneWidget);
    expect(find.text('Доставлено'), findsOneWidget);
    expect(find.textContaining('Причина: сосед недоступен'), findsOneWidget);
  });

  testWidgets('отправка вызывает хранилище; пробелы не отправляются', (
    tester,
  ) async {
    final repository = _FakeChatRepository(const []);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [chatRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(home: ChatScreen(nodeId: _peerId)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));

    await tester.enterText(find.byType(TextField), '   ');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      repository.sends,
      isEmpty,
      reason: 'текст из одних пробелов отклоняется без сохранения',
    );

    await tester.enterText(find.byType(TextField), 'готовый текст');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump(const Duration(milliseconds: 100));
    expect(repository.sends.single.$2, 'готовый текст');
    expect(repository.sends.single.$1, '22' * 32);
  });

  testWidgets('повтор неподтверждённого сообщения вызывает retry', (
    tester,
  ) async {
    final repository = _FakeChatRepository([
      _message(seq: 1, text: 'не дошло', status: ChatMessageStatus.unconfirmed),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [chatRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(home: ChatScreen(nodeId: _peerId)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));

    await tester.tap(find.text('Повторить'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(repository.retries.single.$2, '01' * 16);
    expect(repository.retries.single.$1, '22' * 32);
  });

  testWidgets('опрос диалога останавливается после ухода с экрана', (
    tester,
  ) async {
    final repository = _FakeChatRepository([
      _message(seq: 1, text: 'строка', status: ChatMessageStatus.received),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [chatRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(home: ChatScreen(nodeId: _peerId)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(repository.historyCalls, greaterThanOrEqualTo(1));

    // Уход с экрана: авто-dispose провайдера отменяет таймер опроса.
    await tester.pumpWidget(const SizedBox());
    final readsAfterLeave = repository.historyCalls;
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 700));
    expect(
      repository.historyCalls,
      readsAfterLeave,
      reason: 'опрос не должен продолжаться после закрытия экрана',
    );
  });

  testWidgets('закрытие экрана с удержанным опросом не даёт поздних событий', (
    tester,
  ) async {
    final repository = _FakeChatRepository(const []);
    final hold = Completer<List<ChatMessage>>();
    repository.historyHold = hold;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [chatRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(home: ChatScreen(nodeId: _peerId)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpWidget(const SizedBox());
    // Поздний результат после закрытия экрана не попадает в закрытый
    // контроллер и не вызывает исключения.
    hold.complete([
      _message(seq: 1, text: 'поздний', status: ChatMessageStatus.received),
    ]);
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'отправка обновляет список сохранённых диалогов без перезапуска',
    (tester) async {
      final repository = _GrowingChatRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [chatRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(home: ChatScreen(nodeId: _peerId)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ChatScreen)),
      );
      // Keep the autoDispose provider listened to, as the network screen does.
      // A one-off future read alone can be disposed before its first value.
      final subscription = container.listen(
        savedChatConversationsProvider,
        (_, _) {},
      );
      addTearDown(subscription.close);
      final empty = await container.read(savedChatConversationsProvider.future);
      expect(empty, isEmpty);
      final firstReads = repository.conversationsCalls;

      await tester.enterText(find.byType(TextField), 'новый диалог');
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pump(const Duration(milliseconds: 100));

      final updated = await container.read(
        savedChatConversationsProvider.future,
      );
      expect(repository.conversationsCalls, greaterThan(firstReads));
      expect(updated.single.peerNodeId, _peerId);
      expect(updated.single.lastMessage.text, 'новый диалог');
    },
  );
}

String _hexId(int seq) => seq.toRadixString(16).padLeft(2, '0') * 16;
