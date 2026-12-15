import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/app/app_dependencies.dart';
import 'package:mobile/app/providers.dart';
import 'package:mobile/domain/models/chat_conversation.dart';
import 'package:mobile/domain/models/chat_message.dart';
import 'package:mobile/domain/models/network_snapshot.dart';
import 'package:mobile/domain/repositories/chat_repository.dart';
import 'package:mobile/domain/repositories/network_repository.dart';
import 'package:mobile/features/network/presentation/network_screen.dart';
import 'package:mobile/presentation/material.dart';

final class _FakeNetworkRepository implements NetworkRepository {
  _FakeNetworkRepository(this.snapshot);

  final NetworkSnapshot snapshot;

  @override
  Stream<NetworkSnapshot> watch() => Stream.value(snapshot);

  @override
  Future<void> setEnabled(bool value) async {}

  @override
  Future<void> setBluetoothEnabled(bool value) async {}
}

final class _SavedOnlyChatRepository implements ChatRepository {
  final _conversations = <ChatConversation>[];

  /// Моделирует входящее сообщение, не открывая диалог.
  void receive(String peerNodeId, String text) {
    final seq = _conversations.length + 1;
    _conversations.add(
      ChatConversation(
        peerNodeId: peerNodeId,
        lastSeq: seq,
        lastMessage: ChatMessage(
          seq: seq,
          messageId: 'ee' * 16,
          originNodeId: peerNodeId,
          destinationNodeId: '11' * 32,
          text: text,
          createdAt: DateTime.utc(2026),
          storedAt: DateTime.utc(2026),
          direction: ChatDirection.incoming,
          status: ChatMessageStatus.received,
        ),
      ),
    );
  }

  @override
  Future<ChatMessage> send(String peerNodeId, String text) async =>
      throw UnsupportedError('not used here');

  @override
  Future<ChatMessage> retry(String peerNodeId, String messageId) async =>
      throw UnsupportedError('not used here');

  @override
  Future<ChatHistoryPage> history(
    String peerNodeId, {
    int beforeSeq = 0,
    int limit = 50,
  }) async => ChatHistoryPage(messages: const []);

  @override
  Future<ChatConversationPage> conversations({
    int beforeSeq = 0,
    int limit = 50,
  }) async {
    if (_conversations.isEmpty) {
      return ChatConversationPage(conversations: const []);
    }
    return ChatConversationPage(conversations: List.of(_conversations));
  }
}

void main() {
  testWidgets('экран показывает честные переходы lifecycle', (tester) async {
    Future<void> expectLabel(MeshLifecycle lifecycle, String label) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDependenciesProvider.overrideWithValue(
              AppDependencies.production(
                network: _FakeNetworkRepository(
                  NetworkSnapshot(
                    enabled: lifecycle == MeshLifecycle.running,
                    bluetoothEnabled: true,
                    discovered: const [],
                    lifecycle: lifecycle,
                  ),
                ),
              ),
            ),
          ],
          child: const MaterialApp(home: NetworkScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
    }

    await expectLabel(MeshLifecycle.idle, 'Mesh выключен');
    await expectLabel(MeshLifecycle.starting, 'Mesh запускается…');
    await expectLabel(
      MeshLifecycle.running,
      'Mesh работает: локальный транспорт готов',
    );
    await expectLabel(MeshLifecycle.stopping, 'Mesh останавливается…');
    await expectLabel(
      MeshLifecycle.failed,
      'Последний переход Mesh завершился ошибкой',
    );
    await expectLabel(
      MeshLifecycle.unavailable,
      'Сеть недоступна: транспорт не подключён',
    );
  });

  testWidgets(
    'running не выдаётся за наличие участников, причина ошибки видна',
    (tester) async {
      final dependencies = AppDependencies.production(
        network: _FakeNetworkRepository(
          NetworkSnapshot(
            enabled: true,
            bluetoothEnabled: true,
            discovered: const [],
            lifecycle: MeshLifecycle.failed,
            lastError: 'Запуск сети превысил 25 секунд',
          ),
        ),
      );
      addTearDown(dependencies.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDependenciesProvider.overrideWithValue(dependencies)],
          child: const MaterialApp(home: NetworkScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Обнаруженных участников нет.'), findsOneWidget);
      expect(
        find.textContaining('Причина: Запуск сети превысил'),
        findsOneWidget,
      );
      expect(
        find.textContaining('не означает наличие обнаруженных участников'),
        findsNothing,
        reason: 'подсказка о пустых участниках относится только к running',
      );
    },
  );

  testWidgets('сохранённые офлайн-диалоги доступны отдельной секцией', (
    tester,
  ) async {
    final dependencies = AppDependencies.production(
      network: _FakeNetworkRepository(
        NetworkSnapshot(
          enabled: false,
          bluetoothEnabled: false,
          discovered: const [],
        ),
      ),
      chat: _SavedOnlyChatRepository()
        ..receive('33' * 32, 'последнее сообщение'),
    );
    addTearDown(dependencies.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDependenciesProvider.overrideWithValue(dependencies)],
        child: const MaterialApp(home: NetworkScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Сохранённые диалоги'), findsOneWidget);
    expect(find.textContaining('3333…'), findsOneWidget);
    expect(find.text('последнее сообщение'), findsOneWidget);
  });

  test(
    'список сохранённых диалогов обновляется при входящих без перезапуска',
    () async {
      final chat = _SavedOnlyChatRepository();
      final container = ProviderContainer(
        overrides: [chatRepositoryProvider.overrideWithValue(chat)],
      );
      addTearDown(container.dispose);
      // Экран держит подписку (ref.watch) — контейнер делает то же самое,
      // иначе autoDispose утилизирует провайдер между чтениями.
      final subscription = container.listen(
        savedChatConversationsProvider,
        (_, _) {},
      );
      addTearDown(subscription.close);

      var conversations = await container.read(
        savedChatConversationsProvider.future,
      );
      expect(conversations, isEmpty);

      // Входящий DATA при закрытом диалоге: список видит его в пределах
      // опроса (1 с), перезапуск приложения не требуется.
      chat.receive('33' * 32, 'входящее без диалога');
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      conversations = await container.read(
        savedChatConversationsProvider.future,
      );
      expect(conversations.single.peerNodeId, '33' * 32);
      expect(conversations.single.lastMessage.text, 'входящее без диалога');
    },
  );
}
