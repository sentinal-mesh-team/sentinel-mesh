import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/app/app_dependencies.dart';
import 'package:mobile/app/providers.dart';
import 'package:mobile/domain/models/chat_conversation.dart';
import 'package:mobile/domain/models/chat_message.dart';
import 'package:mobile/domain/models/identity.dart';
import 'package:mobile/domain/models/local_profile.dart';
import 'package:mobile/domain/models/network_snapshot.dart';
import 'package:mobile/domain/repositories/chat_repository.dart';
import 'package:mobile/domain/repositories/local_profile_repository.dart';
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

final class _FixedProfileRepository implements LocalProfileRepository {
  _FixedProfileRepository(this.profile);

  final LocalProfile profile;

  @override
  Future<LocalProfile> get() async => profile;

  @override
  Future<void> updateName(String name) async {}
}

final class _RecordingChatRepository extends _SavedOnlyChatRepository {
  final sentTo = <String>[];

  @override
  Future<ChatMessage> send(String peerNodeId, String text) async {
    sentTo.add(peerNodeId);
    throw UnsupportedError('здесь не используется');
  }
}

/// Профиль, который не завершает загрузку до явного вызова [complete]:
/// воспроизводит переход по NodeID до появления собственного идентификатора.
final class _DelayedProfileRepository implements LocalProfileRepository {
  _DelayedProfileRepository(this.profile);

  final LocalProfile profile;
  final _gate = Completer<void>();

  void complete() {
    if (!_gate.isCompleted) _gate.complete();
  }

  @override
  Future<LocalProfile> get() async {
    await _gate.future;
    return profile;
  }

  @override
  Future<void> updateName(String name) async {}
}

final class _FailingProfileRepository implements LocalProfileRepository {
  @override
  Future<LocalProfile> get() async => throw StateError('профиль недоступен');

  @override
  Future<void> updateName(String name) async {}
}

/// Отдельный роутер с теми же адресами, что и production: маршрут чата
/// показывает полученный NodeID, чтобы тест видел нормализацию.
GoRouter _nodeDialogRouter() => GoRouter(
  initialLocation: '/network',
  routes: [
    GoRoute(path: '/network', builder: (_, _) => const NetworkScreen()),
    GoRoute(
      path: '/network/chat/:nodeId',
      builder: (_, state) => Text('диалог:${state.pathParameters['nodeId']}'),
    ),
  ],
);

Future<void> _pumpNetworkScreen(
  WidgetTester tester, {
  required LocalProfile profile,
  required _RecordingChatRepository chat,
}) => _pumpNetworkScreenWithRepository(
  tester,
  profileRepository: _FixedProfileRepository(profile),
  chat: chat,
);

Future<void> _pumpNetworkScreenWithRepository(
  WidgetTester tester, {
  required LocalProfileRepository profileRepository,
  required _RecordingChatRepository chat,
  bool settle = true,
}) async {
  final dependencies = AppDependencies.production(
    network: _FakeNetworkRepository(
      NetworkSnapshot(
        enabled: true,
        bluetoothEnabled: true,
        discovered: const [],
        lifecycle: MeshLifecycle.running,
      ),
    ),
    chat: chat,
  );
  addTearDown(dependencies.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDependenciesProvider.overrideWithValue(dependencies),
        localProfileRepositoryProvider.overrideWithValue(profileRepository),
      ],
      child: MaterialApp.router(routerConfig: _nodeDialogRouter()),
    ),
  );
  // Индикатор загрузки профиля анимируется бесконечно: ожидающий вариант
  // прокручивает кадры без требования успокоения.
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  /// Секция ручного диалога находится в конце вторичной панели: до неё
  /// прокручивает ленивый список страницы. При анимированном индикаторе
  /// загрузки успокоение недостижимо, поэтому используется прокрутка кадров.
  Future<void> scrollToNodeDialog(WidgetTester tester, {bool settle = true}) async {
    await tester.dragUntilVisible(
      find.text('Открыть диалог по NodeID'),
      find.byType(ListView).last,
      const Offset(0, -120),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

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

  testWidgets('ввод по NodeID отклоняет некорректный и нулевой идентификатор', (
    tester,
  ) async {
    final chat = _RecordingChatRepository();
    await _pumpNetworkScreen(
      tester,
      profile: LocalProfile(id: NodeId('11' * 32), name: 'A'),
      chat: chat,
    );
    await scrollToNodeDialog(tester);

    final field = find.byType(TextField);
    await tester.enterText(field, 'zz');
    await tester.tap(find.text('Открыть диалог по NodeID'));
    await tester.pumpAndSettle();
    expect(find.text('NodeID должен содержать 64 символа 0–9, a–f'), findsOneWidget);
    expect(find.textContaining('диалог:'), findsNothing);

    await tester.enterText(field, '00' * 32);
    await tester.tap(find.text('Открыть диалог по NodeID'));
    await tester.pumpAndSettle();
    expect(
      find.text('Нулевой NodeID не адресует участника сети'),
      findsOneWidget,
    );
    expect(find.textContaining('диалог:'), findsNothing);
    expect(chat.sentTo, isEmpty);

    // Ручная адресация не меняет состояние сети: список соседей остаётся
    // ровно тем, что публикует репозиторий.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(NetworkScreen)),
    );
    final snapshot = container.read(networkProvider).asData?.value;
    expect(snapshot?.discovered, isEmpty);
  });

  testWidgets('ввод собственного NodeID отклоняется формой', (tester) async {
    final chat = _RecordingChatRepository();
    await _pumpNetworkScreen(
      tester,
      profile: LocalProfile(id: NodeId('11' * 32), name: 'A'),
      chat: chat,
    );
    await scrollToNodeDialog(tester);

    await tester.enterText(find.byType(TextField), '11' * 32);
    await tester.tap(find.text('Открыть диалог по NodeID'));
    await tester.pumpAndSettle();
    expect(find.text('Это ваш собственный NodeID'), findsOneWidget);
    expect(find.textContaining('диалог:'), findsNothing);
  });

  testWidgets('валидный ввод открывает чат с нормализованным NodeID', (
    tester,
  ) async {
    final chat = _RecordingChatRepository();
    await _pumpNetworkScreen(
      tester,
      profile: LocalProfile(id: NodeId('11' * 32), name: 'A'),
      chat: chat,
    );
    await scrollToNodeDialog(tester);

    // Регистр ввода нормализуется: маршрут получает строчные hex-символы.
    await tester.enterText(find.byType(TextField), 'AB' * 32);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('диалог:${'ab' * 32}'), findsOneWidget);
  });

  testWidgets(
    'пустой ввод не открывает чат и показывает ошибку формы',
    (tester) async {
      final chat = _RecordingChatRepository();
      await _pumpNetworkScreen(
        tester,
        profile: LocalProfile(id: NodeId('11' * 32), name: 'A'),
        chat: chat,
      );
      await scrollToNodeDialog(tester);

      await tester.tap(find.text('Открыть диалог по NodeID'));
      await tester.pumpAndSettle();
      expect(
        find.text('NodeID должен содержать 64 символа 0–9, a–f'),
        findsOneWidget,
      );
      expect(find.textContaining('диалог:'), findsNothing);
    },
  );

  testWidgets('незагруженный профиль блокирует переход и не обходит проверку', (
    tester,
  ) async {
    final chat = _RecordingChatRepository();
    final delayedRepository = _DelayedProfileRepository(
      LocalProfile(id: NodeId('11' * 32), name: 'A'),
    );
    await _pumpNetworkScreenWithRepository(
      tester,
      profileRepository: delayedRepository,
      chat: chat,
      settle: false,
    );
    await scrollToNodeDialog(tester, settle: false);

    // Собственный NodeID до загрузки профиля: переход заблокирован с
    // понятным состоянием формы, а не выполнен в обход проверки.
    await tester.enterText(find.byType(TextField), '11' * 32);
    await tester.tap(find.text('Открыть диалог по NodeID'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.text('Профиль устройства ещё загружаются, повторите попытку'),
      findsOneWidget,
    );
    expect(find.textContaining('диалог:'), findsNothing);

    // После загрузки профиля карточка «Этот узел» перерисовывается и список
    // сдвигается: повторная прокрутка возвращает кнопку в видимую область.
    delayedRepository.complete();
    await tester.pumpAndSettle();
    await scrollToNodeDialog(tester);
    await tester.tap(find.text('Открыть диалог по NodeID'));
    await tester.pumpAndSettle();
    expect(find.text('Это ваш собственный NodeID'), findsOneWidget);
    expect(find.textContaining('диалог:'), findsNothing);
  });

  testWidgets('недоступный профиль блокирует переход с сообщением формы', (
    tester,
  ) async {
    final chat = _RecordingChatRepository();
    await _pumpNetworkScreenWithRepository(
      tester,
      profileRepository: _FailingProfileRepository(),
      chat: chat,
    );
    await scrollToNodeDialog(tester);

    await tester.enterText(find.byType(TextField), '22' * 32);
    await tester.tap(find.text('Открыть диалог по NodeID'));
    await tester.pumpAndSettle();
    expect(
      find.text('Профиль устройства недоступен, повторите попытку'),
      findsOneWidget,
    );
    expect(find.textContaining('диалог:'), findsNothing);
  });
}
