import 'dart:async';
import 'dart:convert';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/app/app_dependencies.dart';
import 'package:mobile/app/providers.dart';
import 'package:mobile/app/static_mesh_configuration.dart';
import 'package:mobile/core/chat_bridge.dart';
import 'package:mobile/core/go_bridge.dart';
import 'package:mobile/core/network_ffi_models.dart';
import 'package:mobile/data/native/aurora_network_repository.dart';
import 'package:mobile/data/native/ble_transport.dart';
import 'package:mobile/data/native/go_chat_repository.dart';
import 'package:mobile/domain/models/identity.dart';
import 'package:mobile/domain/models/local_profile.dart';
import 'package:mobile/domain/repositories/local_profile_repository.dart';
import 'package:mobile/features/chat/presentation/chat_screen.dart';
import 'package:mobile/features/network/presentation/network_screen.dart';

/// Стенд P1.12: три настоящих Go bridge с отдельными базами. Узел A работает
/// внутри Flutter-теста через настоящий [AuroraNetworkRepository] с подменой
/// только транспортной границы; B и C — отдельные Dart-процессы со статической
/// конфигурацией. Тест проверяет отправку A→B→C, обратный ACK C→B→A,
/// отсутствие дублей и точность списка прямых соседей.
///
/// Реальный ввод-вывод подпроцессов возможен только внутри `tester.runAsync`,
/// поэтому radio узла A кладёт исходящие пакеты в [outbox], а тест доставляет
/// их отдельными шагами; входящие пакеты узел A получает синхронным
/// [AuroraNetworkRepository.onTransportEvent].
void main() {
  testWidgets('статический mesh: A отправляет C через B, ACK возвращается к A', (
    tester,
  ) async {
    final libraryPath = Platform.environment['SENTINEL_CORE_LIBRARY'];
    if (libraryPath == null || libraryPath.isEmpty) {
      markTestSkipped(
        'Требуется собранная библиотека: задайте SENTINEL_CORE_LIBRARY '
        '(команда task core:ffi:test:host)',
      );
      return;
    }
    final peerDart = Platform.environment['SENTINEL_PEER_DART'];
    if (peerDart == null || peerDart.isEmpty) {
      fail(
        'SENTINEL_CORE_LIBRARY задана, но SENTINEL_PEER_DART отсутствует: '
        'тест не может запустить узлы B и C отдельными процессами',
      );
    }

    final directory =
        (await tester.runAsync(
          () => Directory.systemTemp.createTemp('sentinel-static-mesh-'),
        ))!;
    GoBridge? bridge;
    _TestRadio? radio;
    AppDependencies? dependencies;
    final peers = <_MeshPeer>[];
    addTearDown(() async {
      for (final peer in peers.reversed) {
        try {
          await tester.runAsync(() => peer.close());
        } catch (_) {}
      }
      try {
        await dependencies?.dispose();
      } catch (_) {}
      try {
        bridge?.close();
      } catch (_) {}
      try {
        await tester.runAsync(() => directory.delete(recursive: true));
      } catch (_) {}
    });

    final aPath = '${directory.path}/a.db';
    final bPath = '${directory.path}/b.db';
    final cPath = '${directory.path}/c.db';

    // Профили всех трёх узлов существуют до сетевой инициализации, поэтому
    // статические конфигурации можно собрать с настоящими NodeID. C ABI хранит
    // одну базу на процесс, поэтому идентичности B и C создаются в отдельных
    // одноразовых peer-процессах.
    await tester.runAsync(() async {
      final aBridge = GoBridge()..initialize(aPath);
      aId = aBridge.getLocalProfile().id;
      aBridge.close();
      for (final entry in [('b', bPath), ('c', cPath)]) {
        final (name, path) = entry;
        final bootstrap =
            await _MeshPeer.start(peerDart, path, null);
        final profile = await bootstrap.request({'op': 'profile'});
        if (name == 'b') {
          bId = profile['id'] as String;
        } else {
          cId = profile['id'] as String;
        }
        await bootstrap.close();
      }
    });
    expect({aId, bId, cId}, hasLength(3));

    final aConfig = jsonEncode({
      'version': 1,
      'localNodeId': aId,
      'routes': [
        {'destination': cId, 'nextHop': bId, 'hopLimit': 2},
      ],
    });
    final bConfigPath = '${directory.path}/b-routes.json';
    final cConfigPath = '${directory.path}/c-routes.json';
    await tester.runAsync(() async {
      await File(bConfigPath).writeAsString(
        jsonEncode({
          'version': 1,
          'localNodeId': '@LOCAL@',
          'routes': [
            {'destination': aId, 'nextHop': aId, 'hopLimit': 1},
            {'destination': cId, 'nextHop': cId, 'hopLimit': 1},
          ],
        }),
      );
      await File(cConfigPath).writeAsString(
        jsonEncode({
          'version': 1,
          'localNodeId': '@LOCAL@',
          'routes': [
            {'destination': aId, 'nextHop': bId, 'hopLimit': 2},
          ],
        }),
      );
    });

    Future<Map<String, dynamic>> ask(
      _MeshPeer peer,
      Map<String, dynamic> message,
    ) async => (await tester.runAsync(() => peer.request(message)))!;
    Future<Map<String, dynamic>> nextCommandFrom(_MeshPeer peer) async =>
        (await tester.runAsync(() => peer.nextCommand()))!;

    final nodeB =
        (await tester.runAsync(
          () => _MeshPeer.start(peerDart, bPath, bConfigPath),
        ))!;
    peers.add(nodeB);
    final nodeC =
        (await tester.runAsync(
          () => _MeshPeer.start(peerDart, cPath, cConfigPath),
        ))!;
    peers.add(nodeC);
    final bSession = (await ask(nodeB, {'op': 'start'}))['session'] as int;
    final cSession = (await ask(nodeC, {'op': 'start'}))['session'] as int;
    await ask(nodeB, completeMessage(await nextCommandFrom(nodeB)));
    await ask(nodeC, completeMessage(await nextCommandFrom(nodeC)));

    bridge = GoBridge()..initialize(aPath);
    // Пустая конфигурация сохраняет прямой запуск и не создаёт движок;
    // пробельная строка является ошибкой конфигурации ещё до обращения к FFI.
    applyStaticMeshConfiguration(network: bridge.network, configuration: '');
    expect(bridge.network.state, NetworkEngineState.uninitialized);
    expect(
      () => applyStaticMeshConfiguration(
        network: bridge!.network,
        configuration: '   ',
      ),
      throwsA(isA<StaticMeshConfigurationException>()),
    );
    applyStaticMeshConfiguration(
      network: bridge.network,
      configuration: aConfig,
    );
    // Успешная статическая инициализация переводит мост в initialized, как
    // обычный initialize: последующие вызовы и close видят честное состояние.
    expect(bridge.network.state, NetworkEngineState.initialized);

    final testRadio = _TestRadio();
    radio = testRadio;
    final chat = GoChatRepository(ChatBridge(bridge.library));
    final repository = AuroraNetworkRepository.raw(
      network: bridge.network,
      radio: radio,
    );
    dependencies = AppDependencies.production(
      network: repository,
      chat: chat,
      disposeNetwork: repository.dispose,
    );

    final router = GoRouter(
      initialLocation: '/network',
      routes: [
        GoRoute(path: '/network', builder: (_, _) => const NetworkScreen()),
        GoRoute(
          path: '/network/chat/:nodeId',
          builder: (_, state) =>
              ChatScreen(nodeId: state.pathParameters['nodeId']!),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDependenciesProvider.overrideWithValue(dependencies),
          localProfileRepositoryProvider.overrideWithValue(
            _FixedProfileRepository(LocalProfile(id: NodeId(aId), name: 'A')),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();

    // Запуск сети: таймеры Repository фейковые, поэтому START обрабатывается
    // только при прокрутке фейкового времени.
    final enabling = repository.setEnabled(true);
    for (var attempt = 0; attempt < 100 && testRadio.launch == null; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await enabling;
    if (testRadio.launch == null) fail('Repository не запустил транспорт');
    final launch = testRadio.launch!;
    void aReceive(String bytes) => repository.onTransportEvent(
      launch,
      TransportEvent(
        TransportEventType.received,
        ConnectionId('a-b'),
        data: base64Decode(bytes),
      ),
    );
    // Доставка исходящих пакетов узла A настоящим вводом-выводом.
    Future<void> drainOutbox() => tester.runAsync(() async {
      while (testRadio.outbox.isNotEmpty) {
        final (_, packet) = testRadio.outbox.removeFirst();
        await nodeB.request({
          'op': 'emit',
          'session': bSession,
          'type': 'received',
          'connection': 'b-a',
          'data': base64Encode(packet),
        });
      }
    });

    // HELLO: A видит только B, B — A и C, C — только B. Линка A–C нет.
    // Таймеры Repository фейковые: SEND HELLO попадает в outbox на pump.
    // Каждая сторона поднимает линк до получения чужого HELLO, иначе пакет
    // отбрасывается как неизвестное соединение.
    repository.onTransportEvent(
      launch,
      TransportEvent(
        TransportEventType.connected,
        ConnectionId('a-b'),
      ),
    );
    await ask(nodeB, {
      'op': 'emit',
      'session': bSession,
      'type': 'connected',
      'connection': 'b-a',
    });
    await tester.pump(const Duration(milliseconds: 60));
    await drainOutbox();
    final bHelloToA = await nextCommandFrom(nodeB);
    aReceive(bHelloToA['data'] as String);
    await ask(nodeB, completeMessage(bHelloToA));
    await ask(nodeB, {
      'op': 'emit',
      'session': bSession,
      'type': 'connected',
      'connection': 'b-c',
    });
    await ask(nodeC, {
      'op': 'emit',
      'session': cSession,
      'type': 'connected',
      'connection': 'c-b',
    });
    final bHelloToC = await nextCommandFrom(nodeB);
    await ask(nodeC, {
      'op': 'emit',
      'session': cSession,
      'type': 'received',
      'connection': 'c-b',
      'data': bHelloToC['data'],
    });
    await ask(nodeB, completeMessage(bHelloToC));
    final cHello = await nextCommandFrom(nodeC);
    await ask(nodeB, {
      'op': 'emit',
      'session': bSession,
      'type': 'received',
      'connection': 'b-c',
      'data': cHello['data'],
    });
    await ask(nodeC, completeMessage(cHello));

    final neighborsSettled = await tester.runAsync(() async {
      final deadline = Stopwatch()..start();
      while (deadline.elapsed < const Duration(seconds: 10)) {
        final aNeighbors = bridge!.network.neighbors();
        final bNeighbors =
            (await nodeB.request({'op': 'neighbors'}))['neighbors'] as List;
        final cNeighbors =
            (await nodeC.request({'op': 'neighbors'}))['neighbors'] as List;
        final settled =
            aNeighbors.length == 1 &&
            aNeighbors.single.nodeId == bId &&
            bNeighbors.length == 2 &&
            bNeighbors.any((n) => n['nodeId'] == aId) &&
            bNeighbors.any((n) => n['nodeId'] == cId) &&
            cNeighbors.length == 1 &&
            cNeighbors.single['nodeId'] == bId;
        if (settled) return true;
      }
      debugPrint(
        'ТАЙМ-АУТ СОСЕДСТВА a=${bridge!.network.neighbors().map((n) => n.nodeId)} '
        'bErr=${(await nodeB.request({'op': 'error'}))['error']}');
      return false;
    });
    if (neighborsSettled != true) fail('Соседство A/B/C не установилось за 10 секунд');

    // UI: известный C открывается через действие экрана «Сеть» и существующий
    // маршрут чата; получатель — конечный C, а не транзитный B.
    await tester.dragUntilVisible(
      find.text('Открыть диалог по NodeID'),
      find.byType(ListView).last,
      const Offset(0, -120),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), cId.toUpperCase());
    await tester.tap(find.text('Открыть диалог по NodeID'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Диалог'), findsOneWidget);
    expect(find.text('Сообщений пока нет.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'привет через B');
    await tester.tap(find.byIcon(Icons.send_rounded));
    // DATA проходит настоящий ChatBridge и C ABI: A→B→C, ACK удерживается.
    for (var attempt = 0; attempt < 100 && radio.outbox.isEmpty; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(radio.outbox, isNotEmpty);
    await drainOutbox();
    // B уже получил DATA как событие на 'b-a' и выставил пересылку на C.
    final forwardedData = await nextCommandFrom(nodeB);
    expect(forwardedData['type'], 'send');
    expect(forwardedData['connection'], 'b-c');
    final dataBytes = forwardedData['data'] as String;
    await ask(nodeC, {
      'op': 'emit',
      'session': cSession,
      'type': 'received',
      'connection': 'c-b',
      'data': dataBytes,
    });
    final ackAtC = await nextCommandFrom(nodeC);
    expect(ackAtC['type'], 'send');

    await tester.runAsync(() async {
      final deadline = Stopwatch()..start();
      while (deadline.elapsed < const Duration(seconds: 10)) {
        final page = await chat.history(cId);
        if (page.messages.length == 1) return;
      }
      fail('Исходящее сообщение не сохранилось на A');
    });
    // Пока ACK удерживается: C хранит запись, A ещё не видит доставку,
    // история B пуста — транзит ничего не сохраняет.
    final cHistory =
        (await ask(nodeC, {'op': 'chatMessages', 'peer': aId}))['messages']
            as List;
    expect(cHistory, hasLength(1));
    expect((cHistory.single as Map)['text'], 'привет через B');
    final bHistory =
        (await ask(nodeB, {'op': 'chatMessages', 'peer': aId}))['messages']
            as List;
    expect(bHistory, isEmpty);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Ожидает подтверждения'), findsOneWidget);
    expect(find.text('Доставлено'), findsNothing);

    // ACK C→B→A: статус на A меняется ровно после прохождения обратного пути.
    await ask(nodeC, completeMessage(ackAtC));
    await ask(nodeB, {
      'op': 'emit',
      'session': bSession,
      'type': 'received',
      'connection': 'b-c',
      'data': ackAtC['data'],
    });
    final ackForward = await nextCommandFrom(nodeB);
    expect(ackForward['connection'], 'b-a');
    aReceive(ackForward['data'] as String);
    await ask(nodeB, completeMessage(ackForward));
    await tester.runAsync(() async {
      final deadline = Stopwatch()..start();
      while (deadline.elapsed < const Duration(seconds: 10)) {
        final page = await chat.history(cId);
        if (page.messages.single.status.label == 'Доставлено') return;
      }
      fail('ACK не подтвердил доставку на A');
    });
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Доставлено'), findsOneWidget);
    expect(find.text('Ожидает подтверждения'), findsNothing);

    // Повторная передача DATA не создаёт вторую запись на C; повтор ACK
    // не меняет подтверждённый результат.
    await ask(nodeC, {
      'op': 'emit',
      'session': cSession,
      'type': 'received',
      'connection': 'c-b',
      'data': dataBytes,
    });
    final repeatedAck = await nextCommandFrom(nodeC);
    await ask(nodeC, completeMessage(repeatedAck));
    aReceive(ackForward['data'] as String);
    await tester.pump(const Duration(milliseconds: 600));
    final cAfterRepeat =
        (await ask(nodeC, {'op': 'chatMessages', 'peer': aId}))['messages']
            as List;
    expect(cAfterRepeat, hasLength(1));
    final aAfterRepeat = await chat.history(cId);
    expect(aAfterRepeat.messages, hasLength(1));
    expect(aAfterRepeat.messages.single.status.label, 'Доставлено');

    // Недоступный следующий узел: ссылка B–C разорвана, пересылка не
    // выполняется, фиктивной доставки нет.
    await ask(nodeB, {
      'op': 'emit',
      'session': bSession,
      'type': 'disconnected',
      'connection': 'b-c',
    });
    await ask(nodeC, {
      'op': 'emit',
      'session': cSession,
      'type': 'disconnected',
      'connection': 'c-b',
    });
    await tester.runAsync(() async {
      final deadline = Stopwatch()..start();
      while (deadline.elapsed < const Duration(seconds: 10)) {
        final bNeighbors =
            (await nodeB.request({'op': 'neighbors'}))['neighbors'] as List;
        if (bNeighbors.length == 1) return;
      }
      fail('Ссылка B–C не разорвалась');
    });

    await tester.enterText(find.byType(TextField), 'второе сообщение');
    await tester.tap(find.byIcon(Icons.send_rounded));
    for (var attempt = 0; attempt < 100 && radio.outbox.isEmpty; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(radio.outbox, isNotEmpty);
    await drainOutbox();
    // Пересылка невозможна: ссылка B–C разорвана, B записывает отказ и не
    // выставляет никакой команды; фиктивной доставки нет.
    await tester.runAsync(() async {
      final deadline = Stopwatch()..start();
      while (deadline.elapsed < const Duration(seconds: 10)) {
        final error = (await nodeB.request({'op': 'error'}))['error'] as String?;
        if (error != null && error.contains('neighbour')) return;
      }
      fail('B не записал отказ пересылки при недоступном следующем узле');
    });
    final cFinal =
        (await ask(nodeC, {'op': 'chatMessages', 'peer': aId}))['messages']
            as List;
    expect(cFinal, hasLength(1));
    final aFinal = await chat.history(cId);
    expect(aFinal.messages, hasLength(2));
    final secondRow = aFinal.messages
        .where((m) => m.text == 'второе сообщение')
        .single;
    expect(secondRow.status.label, 'Ожидает подтверждения');
    await tester.pump(const Duration(milliseconds: 600));
    // На A по-прежнему нет статуса доставки для второго сообщения.
    expect(find.text('Доставлено'), findsOneWidget);

    // Штатная остановка сети: движок перестаёт быть запущенным, polling и
    // таймеры репозитория освобождаются до завершения теста.
    await repository.setEnabled(false);
    await tester.pump(const Duration(milliseconds: 100));
    expect(bridge.network.state, isNot(NetworkEngineState.running));
    // Останавливает фейковый polling-таймер до инварианта теста; полный
    // dispose зависимостей выполняется в tearDown.
    bridge.network.stopPolling();
    await tester.pump(const Duration(milliseconds: 100));
  });
}

Map<String, dynamic> completeMessage(
  Map<String, dynamic> command, {
  String? error,
}) {
  final message = <String, dynamic>{
    'op': 'complete',
    'session': command['session'],
    'id': command['id'],
    'type': command['type'],
  };
  if (error != null) message['error'] = error;
  return message;
}

String aId = '';
String bId = '';
String cId = '';

final class _FixedProfileRepository implements LocalProfileRepository {
  _FixedProfileRepository(this.profile);

  final LocalProfile profile;

  @override
  Future<LocalProfile> get() async => profile;

  @override
  Future<void> updateName(String name) async {}
}

/// Транспортная подмена узла A: пакеты попадают в исходящую очередь, тест
/// доставляет их настоящим вводом-выводом внутри `tester.runAsync`.
final class _TestRadio implements BleTransport {
  final outbox = Queue<(ConnectionId, Uint8List)>();
  TransportLaunch? launch;

  @override
  Future<bool> isPowered() async => true;

  @override
  Future<void> setPowered(bool value) async {}

  @override
  void prohibitProbe() {}

  @override
  Future<void> start(TransportLaunch launch) async {
    this.launch = launch;
  }

  @override
  Future<void> stop() async {
    launch = null;
  }

  @override
  Future<void> send(
    ConnectionId connection,
    Uint8List packet, {
    Duration? budget,
  }) async {
    outbox.addLast((connection, packet));
  }

  @override
  List<String> get diagnostics => const [];
}

final class _MeshPeer {
  _MeshPeer(this.process, this.lines);

  final Process process;
  final StreamIterator<String> lines;

  static Future<_MeshPeer> start(
    String dartExecutable,
    String db,
    String? routesFile,
  ) async {
    final process = await Process.start(dartExecutable, [
      '--packages=.dart_tool/package_config.json',
      'tool/network_ffi_test.dart',
      'peer',
      db,
      ?routesFile,
    ], environment: Platform.environment);
    unawaited(process.stderr.drain<void>());
    return _MeshPeer(
      process,
      StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ),
    );
  }

  Future<Map<String, dynamic>> request(Map<String, dynamic> message) async {
    process.stdin.writeln(jsonEncode(message));
    final ready = await lines.moveNext();
    if (!ready) throw StateError('узел ${message['op']} неожиданно завершился');
    final response = jsonDecode(lines.current) as Map<String, dynamic>;
    if (response.containsKey('error') &&
        message['op'] != 'error' &&
        message['expectError'] != true) {
      throw StateError('узел ${message['op']}: ${response['error']}');
    }
    return response;
  }

  Future<Map<String, dynamic>> nextCommand() async {
    final stopwatch = Stopwatch()..start();
    while (stopwatch.elapsed < const Duration(seconds: 10)) {
      final command =
          (await request({'op': 'poll'}))['command'] as Map<String, dynamic>?;
      if (command != null) return command;
    }
    throw StateError('узел не выдал команду за 10 секунд');
  }

  Future<void> close() async {
    // Движок узла останавливается штатно: GoBridge.close отказывает при
    // запущенном Engine.
    try {
      await request({'op': 'stop'});
    } catch (_) {}
    await request({'op': 'close'});
    await process.stdin.close();
    await lines.cancel();
    final code = await process.exitCode;
    if (code != 0) throw StateError('узел завершился с кодом $code');
  }
}
