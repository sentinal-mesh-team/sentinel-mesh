import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/network_ffi_models.dart';
import 'package:mobile/data/native/aurora_bluez_gatt.dart';
import 'package:mobile/data/native/aurora_bluez_transport.dart';
import 'package:mobile/data/native/ble_frames.dart';
import 'package:mobile/data/native/ble_transport.dart';
import 'package:mobile/data/native/bluez_client.dart';
import 'package:mobile/data/native/network_diagnostics.dart';

import 'support/ble_lifecycle/fake_bluez_client.dart';
import 'support/ble_lifecycle/fake_clock.dart';
import 'support/ble_lifecycle/fake_transport.dart';

void main() {
  late FakeClock clock;
  late FakeBluezClient client;
  late AuroraBluezTransport transport;
  late TransportLaunch launch;
  final events = <TransportEvent>[];

  setUp(() {
    clock = FakeClock();
    client = FakeBluezClient();
    events.clear();
    transport = AuroraBluezTransport(
      onEvent: (_, event) => events.add(event),
      client: client,
      clock: clock,
    );
    launch = TransportLaunch(session: 7);
  });

  Future<void> pumpUntil(
    bool Function() condition, [
    String reason = '',
  ]) async {
    for (var i = 0; i < 200 && !condition(); i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(condition(), isTrue, reason: reason);
  }

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Провоцирует такты опроса готового GATT: FakeClock проходит интервалы
  /// опроса, пока попытка не опубликует Connected.
  Future<void> runUntilConnected({int maxTicks = 50}) async {
    for (var tick = 0; tick < maxTicks; tick++) {
      clock.elapse(const Duration(milliseconds: 250));
      await settle();
      if (events.any((event) => event.type == TransportEventType.connected)) {
        return;
      }
    }
    fail('попытка не опубликовала Connected за отведённые такты');
  }

  Future<void> startTransport({bool withPeer = true}) async {
    if (withPeer) {
      client.addPeerDevice();
      client.addPeerCharacteristic();
    }
    await transport.start(launch);
    if (!withPeer) return;
    await pumpUntil(
      () => events.any((event) => event.type == TransportEventType.connected),
      'the peer must be discovered and connected',
    );
  }

  Future<void> expectNoUnhandled(Future<void> Function() action) async {
    final uncaught = <Object>[];
    final done = Completer<void>();
    Object? actionFailure;
    runZonedGuarded(() async {
      try {
        await action();
      } catch (error) {
        actionFailure = error;
      } finally {
        done.complete();
      }
    }, (error, stack) => uncaught.add(error));
    await done.future;
    expect(actionFailure, isNull);
    expect(uncaught, isEmpty);
  }

  test('typed D-Bus registration failure keeps its original error', () async {
    await expectNoUnhandled(() async {
      client.typedMethodReplies = true;
      client.callErrors['RegisterAdvertisement'] = StateError(
        'advertising refused',
      );
      await expectLater(transport.start(launch), throwsStateError);
      await settle();
    });
    expect(client.methodCalls, contains('UnregisterApplication'));
    await transport.stop();
  });

  test(
    'typed D-Bus send failure creates no unhandled catchError error',
    () async {
      await expectNoUnhandled(() async {
        client.typedMethodReplies = true;
        await startTransport();
        client.callErrors['WriteValue'] = StateError('write refused');
        await expectLater(
          transport.send(
            events.first.connection,
            Uint8List.fromList([1, 2, 3]),
          ),
          throwsStateError,
        );
        await settle();
        await transport.stop();
      });
    },
  );

  test(
    'после тайм-аута Connect запрос не возобновляется, восстановление через проверку GATT',
    () async {
      client.addPeerDevice();
      client.addPeerCharacteristic();
      client.callErrors['Connect'] = TimeoutException(
        'Connect reply timed out',
      );
      await transport.start(launch);
      await settle();
      expect(events, isEmpty);
      expect(
        client.methodCalls.where((call) => call == 'Connect'),
        hasLength(1),
      );

      // Попытка исчерпывает ограниченное ожидание готового GATT, шлюз запускает
      // следующую попытку: завершение первого Connect не подтверждено, поэтому
      // второй запрос не посылается вовсе.
      clock.elapse(const Duration(seconds: 10));
      await pumpUntil(
        () => transport.centralRetryGatePending,
        'после исчерпания ожидания запланирован шлюз повтора',
      );
      clock.elapse(const Duration(seconds: 3));
      await settle();
      expect(
        client.methodCalls.where((call) => call == 'Connect'),
        hasLength(1),
        reason: 'неопределённый Connect не возобновляется новым запросом',
      );

      // BlueZ завершает текущее подключение: попытка восстанавливает подписку
      // через проверку GATT, по-прежнему без второго Connect.
      client.completePeerConnection();
      await runUntilConnected();
      expect(
        client.methodCalls.where((call) => call == 'Connect'),
        hasLength(1),
      );
      expect(
        client.called('StartNotify'),
        isTrue,
        reason: 'восстановление подписывается собственным StartNotify',
      );
      await transport.stop();
    },
  );

  test('STOP cancels the retry after a Connect timeout', () async {
    client.addPeerDevice();
    client.callErrors['Connect'] = TimeoutException('Connect reply timed out');
    await transport.start(launch);
    await settle();
    await transport.stop();
    await settle();
    clock.elapse(const Duration(seconds: 30));
    await settle();
    expect(client.methodCalls.where((call) => call == 'Connect'), hasLength(1));
    expect(events, isEmpty);
    expect(
      clock.hasPendingTimers,
      isFalse,
      reason: 'STOP отменяет ограниченное ожидание и таймеры повтора',
    );
  });

  test(
    'истечение срока не возобновляет неопределённый Connect, лимит конечен',
    () async {
      client.addPeerDevice();
      client.addPeerCharacteristic();
      client.callErrors['Connect'] = TimeoutException(
        'Connect reply timed out',
      );
      await transport.start(launch);
      await settle();

      // Одна попытка: 10 секунд ограниченного ожидания готового GATT плюс
      // 3 секунды шлюза повтора перед следующей попыткой.
      Future<void> runOutAttempt() async {
        clock.elapse(const Duration(seconds: 10));
        await pumpUntil(
          () => transport.centralRetryGatePending,
          'после исчерпания ожидания запланирован шлюз повтора',
        );
        clock.elapse(const Duration(seconds: 3));
        await settle();
      }

      client.callErrors['Connect'] = DBusMethodResponseException(
        DBusMethodErrorResponse('org.bluez.Error.InProgress', []),
      );
      await runOutAttempt();
      await runOutAttempt();
      expect(
        client.methodCalls.where((call) => call == 'Connect'),
        hasLength(1),
        reason: 'повторные попытки не посылают новый Connect поверх текущего',
      );
      clock.elapse(const Duration(seconds: 30));
      await settle();
      expect(
        client.methodCalls.where((call) => call == 'Connect'),
        hasLength(1),
      );
      expect(events, isEmpty);
      expect(
        transport.diagnostics.any(
          (message) => message.contains('central retry limit reached'),
        ),
        isTrue,
      );

      // BlueZ завершает подключение: сигнал возвращает соседа через проверку
      // GATT — по-прежнему ровно один Connect за всё время.
      client.completePeerConnection();
      client.emit(
        BluezPropertiesChanged(
          DBusObjectPath(fakePeerDevicePath),
          'org.bluez.Device1',
          {'Connected': DBusBoolean(true)},
        ),
      );
      await pumpUntil(
        () => events.any((event) => event.type == TransportEventType.connected),
        'сигнал BlueZ восстанавливает соседа через проверку GATT',
      );
      expect(
        client.methodCalls.where((call) => call == 'Connect'),
        hasLength(1),
      );
      expect(client.called('StartNotify'), isTrue);
      await transport.stop();
    },
  );

  test(
    'готовый GATT восстанавливается собственным StartNotify без Connect',
    () async {
      // Поле 1.3.0-1: после разрыва BlueZ сам держит Connected=true и
      // разрешённые сервисы; повторный Connect в такой ситуации зависал.
      client.addPeerDevice(connected: true, servicesResolved: true);
      client.addPeerCharacteristic();

      await transport.start(launch);
      await pumpUntil(
        () => events.any((event) => event.type == TransportEventType.connected),
        'готовый собственный GATT подключается без нового Connect',
      );

      expect(
        client.methodCalls.where((call) => call == 'Connect'),
        isEmpty,
        reason: 'готовый принадлежный GATT не подключается повторно',
      );
      expect(
        client.called('StartNotify'),
        isTrue,
        reason: 'восстановление подписывается собственным StartNotify',
      );
      expect(
        events.where((event) => event.type == TransportEventType.connected),
        hasLength(1),
      );
      expect(events.first.type, TransportEventType.connected);
      await transport.stop();
    },
  );

  test(
    'подписка подтверждается на характеристику открываемого линка',
    () async {
      client.addPeerDevice();
      client.addPeerCharacteristic();
      client.callGates['StartNotify'] = Deferred();
      await transport.start(launch);
      await pumpUntil(() => client.called('StartNotify'));

      // Пока StartNotify первой характеристики в полёте, сосед публикует
      // другую характеристику Mesh вместо прежней.
      client.objects.remove(DBusObjectPath(fakePeerCharacteristicPath));
      client.objects[DBusObjectPath(
        '$fakePeerDevicePath/service0020/char0022',
      )] = {
        'org.bluez.GattCharacteristic1': {
          'UUID': DBusString('c0e0a4f1-8d75-4f4a-a111-25a4a8f31932'),
          'Flags': DBusArray.string(['write', 'notify']),
          'Notifying': DBusBoolean(false),
        },
      };
      client.callGates['StartNotify']!.complete();
      await pumpUntil(
        () => transport.centralRetryGatePending,
        'замена характеристики без своей подписки не открывает линк',
      );
      expect(
        events.where((event) => event.type == TransportEventType.connected),
        isEmpty,
        reason: 'нет подписки на новую характеристику — нет Connected',
      );

      // Повторная попытка подписывается на новую характеристику и открывает
      // линк именно на неё.
      clock.elapse(const Duration(seconds: 3));
      await pumpUntil(
        () => events.any((event) => event.type == TransportEventType.connected),
        'повторная попытка открывает линк на новую характеристику',
      );
      expect(
        client.methodCalls.where((call) => call == 'StartNotify'),
        hasLength(2),
        reason: 'вторая подписка выполняется собственным StartNotify',
      );
      final connection = events
          .lastWhere((event) => event.type == TransportEventType.connected)
          .connection;
      await transport.send(connection, Uint8List.fromList([1, 2, 3]));
      final write = client.calls.lastWhere((call) => call.$1 == 'WriteValue');
      expect(
        write.$2.value,
        '/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF/service0020/char0022',
        reason: 'линк адресует характеристику с собственной подпиской',
      );
      await transport.stop();
    },
  );

  test('чужой Notifying=true не заменяет собственную подписку', () async {
    client.addPeerDevice(connected: true, servicesResolved: true);
    client.addPeerCharacteristic();
    client.markPeerNotifying();

    await transport.start(launch);
    await pumpUntil(
      () => events.any((event) => event.type == TransportEventType.connected),
    );

    expect(client.methodCalls.where((call) => call == 'Connect'), isEmpty);
    expect(
      client.methodCalls.where((call) => call == 'StartNotify'),
      hasLength(1),
      reason: 'чужой Notifying=true требует собственного StartNotify',
    );

    // Линк работает в обе стороны: входящие байты собираются в пакет.
    final packet = Uint8List.fromList(List.generate(40, (i) => i & 0xFF));
    for (final frame in BleFrames.split(packet)) {
      client.peerNotify(frame);
    }
    await pumpUntil(
      () => events.any((event) => event.type == TransportEventType.received),
    );
    expect(
      events.lastWhere((e) => e.type == TransportEventType.received).data,
      packet,
    );
    await transport.stop();
  });

  test(
    'позднее завершение BlueZ восстанавливает линк после тайм-аута Connect',
    () async {
      client.addPeerDevice();
      client.addPeerCharacteristic();
      client.callErrors['Connect'] = TimeoutException(
        'Connect reply timed out',
      );
      await transport.start(launch);
      await settle();
      expect(
        client.methodCalls.where((call) => call == 'Connect'),
        hasLength(1),
      );

      // Текущее подключение в BlueZ завершается само: попытка подхватывает
      // готовый GATT и восстанавливается без второго Connect.
      client.completePeerConnection();
      await runUntilConnected();

      expect(
        client.methodCalls.where((call) => call == 'Connect'),
        hasLength(1),
        reason: 'второй Connect поверх истёгшего не запускается',
      );
      expect(client.called('StartNotify'), isTrue);
      await transport.stop();
    },
  );

  test('ответ InProgress ожидает текущее подключение', () async {
    client.addPeerDevice();
    client.addPeerCharacteristic();
    client.callErrors['Connect'] = DBusMethodResponseException(
      DBusMethodErrorResponse('org.bluez.Error.InProgress', []),
    );
    await transport.start(launch);
    await settle();
    expect(client.methodCalls.where((call) => call == 'Connect'), hasLength(1));

    client.completePeerConnection();
    await runUntilConnected();

    expect(
      client.methodCalls.where((call) => call == 'Connect'),
      hasLength(1),
      reason: 'текущее подключение ожидается, а не запрашивается повторно',
    );
    await transport.stop();
  });

  test('чужой сервис под устройством не подтверждает линк Mesh', () async {
    client.addPeerDevice(connected: true, servicesResolved: true);
    client.addPeerCharacteristic();
    // Характеристика есть, но её сервис — не Sentinel Mesh: принадлежность
    // неполная, подписка и линк недопустимы.
    client.objects[DBusObjectPath(
      fakePeerServicePath,
    )]?['org.bluez.GattService1']?['UUID'] = DBusString(
      '0000fef8-0000-1000-8000-00805f9b34fb',
    );

    await transport.start(launch);
    await settle();
    expect(
      client.methodCalls.where((call) => call == 'Connect'),
      isEmpty,
      reason: 'the connected device must not be re-connected',
    );
    await pumpUntil(
      () => transport.centralRetryGatePending,
      'первая попытка планирует шлюз повтора',
    );
    clock.elapse(const Duration(seconds: 3));
    await pumpUntil(
      () => transport.centralRetryGatePending,
      'вторая попытка планирует шлюз повтора',
    );
    clock.elapse(const Duration(seconds: 3));
    await pumpUntil(
      () => transport.diagnostics.any(
        (message) => message.contains('central retry limit reached'),
      ),
    );

    expect(
      events.where((event) => event.type == TransportEventType.connected),
      isEmpty,
      reason: 'чужой сервис никогда не подтверждает линк Mesh',
    );
    expect(client.methodCalls, isNot(contains('StartNotify')));
    await transport.stop();
  });

  test('характеристика без возможности notify не принадлежит Mesh', () async {
    client.addPeerDevice(connected: true, servicesResolved: true);
    client.addPeerCharacteristic();
    client.objects[DBusObjectPath(
      fakePeerCharacteristicPath,
    )]?['org.bluez.GattCharacteristic1']?['Flags'] = DBusArray.string([
      'write',
    ]);

    await transport.start(launch);
    await settle();
    await pumpUntil(
      () => transport.centralRetryGatePending,
      'первая попытка планирует шлюз повтора',
    );
    clock.elapse(const Duration(seconds: 3));
    await pumpUntil(
      () => transport.centralRetryGatePending,
      'вторая попытка планирует шлюз повтора',
    );
    clock.elapse(const Duration(seconds: 3));
    await pumpUntil(
      () => transport.diagnostics.any(
        (message) => message.contains('central retry limit reached'),
      ),
    );

    expect(
      events.where((event) => event.type == TransportEventType.connected),
      isEmpty,
      reason: 'без возможности notify подписка невозможна',
    );
    expect(client.methodCalls, isNot(contains('StartNotify')));
    await transport.stop();
  });

  test(
    'повторные сигналы готового GATT публикуют один Connected на поколение',
    () async {
      client.addPeerDevice(connected: true, servicesResolved: true);
      client.addPeerCharacteristic();
      await transport.start(launch);
      await pumpUntil(
        () => events.any((event) => event.type == TransportEventType.connected),
      );

      // Повторные сигналы того же готового состояния не создают новую попытку
      // и не дублируют подписку живого линка.
      for (var round = 0; round < 3; round++) {
        client.emit(
          BluezPropertiesChanged(
            DBusObjectPath(fakePeerDevicePath),
            'org.bluez.Device1',
            {
              'Connected': DBusBoolean(true),
              'ServicesResolved': DBusBoolean(true),
            },
          ),
        );
        client.emit(
          BluezInterfacesAdded(DBusObjectPath(fakePeerServicePath), {
            'org.bluez.GattService1': {
              'UUID': DBusString('c0e0a4f0-8d75-4f4a-a111-25a4a8f31932'),
            },
          }),
        );
        client.emit(
          BluezInterfacesAdded(DBusObjectPath(fakePeerCharacteristicPath), {
            'org.bluez.GattCharacteristic1': {
              'UUID': DBusString('c0e0a4f1-8d75-4f4a-a111-25a4a8f31932'),
              'Flags': DBusArray.string(['write', 'notify']),
            },
          }),
        );
      }
      await settle();

      expect(
        events.where((event) => event.type == TransportEventType.connected),
        hasLength(1),
      );
      expect(
        events.where((event) => event.type == TransportEventType.disconnected),
        isEmpty,
      );
      expect(
        client.methodCalls.where((call) => call == 'StartNotify'),
        hasLength(1),
        reason: 'живой линк сохраняет единственную подписку',
      );
      await transport.stop();
    },
  );

  test('снимок не продлевает срок ожидания готового GATT', () async {
    client.addPeerDevice();
    client.addPeerCharacteristic();
    client.callErrors['Connect'] = TimeoutException('Connect reply timed out');
    await transport.start(launch);
    await settle();

    // Опрос готового GATT идёт циклами по 250 мс; на последнем такте перед
    // сроком снимок зависает на шлюзе теста.
    for (var tick = 0; tick < 38; tick++) {
      clock.elapse(const Duration(milliseconds: 250));
      await settle();
    }
    client.managedObjectsGate = Deferred();
    final pollsBefore = client.methodCalls
        .where((call) => call == 'GetManagedObjects')
        .length;
    clock.elapse(const Duration(milliseconds: 250));
    await settle();
    expect(
      client.methodCalls.where((call) => call == 'GetManagedObjects').length,
      pollsBefore + 1,
      reason: 'последний снимок срока завис на шлюзе',
    );

    // Ответ снимка за сроком не принимается: срок истекает вовремя, попытка
    // заканчивается ограниченным исходом без Connected.
    clock.elapse(const Duration(milliseconds: 3750));
    await pumpUntil(
      () => transport.centralRetryGatePending,
      'истёгший срок планирует шлюз повтора',
    );
    expect(
      events.where((event) => event.type == TransportEventType.connected),
      isEmpty,
      reason: 'снимок не может опубликовать Connected за сроком',
    );
    expect(client.methodCalls.where((call) => call == 'Connect'), hasLength(1));

    // Зависший ответ снимка позже ни на что не влияет.
    client.managedObjectsGate!.complete();
    await settle();
    expect(
      events.where((event) => event.type == TransportEventType.connected),
      isEmpty,
    );

    // BlueZ завершает подключение: следующая попытка восстанавливает подписку
    // через готовый GATT, по-прежнему без второго Connect.
    client.completePeerConnection();
    clock.elapse(const Duration(seconds: 3));
    await pumpUntil(
      () => events.any((event) => event.type == TransportEventType.connected),
      'следующая попытка восстанавливается через готовый GATT',
    );
    expect(client.methodCalls.where((call) => call == 'Connect'), hasLength(1));
    await transport.stop();
  });

  test(
    'STOP во время снимка BlueZ не оставляет старых событий, новый START восстанавливается',
    () async {
      await startTransport();
      final firstConnection = events.first.connection;
      client.managedObjectsGate = Deferred();

      // Физический разрыв: попытка восстановления после шлюза зависает на
      // ограниченном снимке BlueZ.
      client.emit(
        BluezPropertiesChanged(
          DBusObjectPath(fakePeerDevicePath),
          'org.bluez.Device1',
          {'Connected': DBusBoolean(false)},
        ),
      );
      await pumpUntil(
        () => events.any(
          (event) => event.type == TransportEventType.disconnected,
        ),
      );
      final snapshotsBefore = client.methodCalls
          .where((call) => call == 'GetManagedObjects')
          .length;
      clock.elapse(const Duration(seconds: 3));
      await pumpUntil(
        () =>
            client.methodCalls
                .where((call) => call == 'GetManagedObjects')
                .length >
            snapshotsBefore,
        'попытка восстановления зависает на ограниченном снимке',
      );

      await transport.stop().timeout(const Duration(seconds: 2));
      await settle();
      // Зависший ответ ещё удерживается шлюзом: STOP обязан завершить
      // ожидание вместе с его таймером срока, не дожидаясь ответа.
      expect(
        clock.hasPendingTimers,
        isFalse,
        reason: 'STOP отменяет таймер срока зависшего снимка',
      );
      expect(
        events.where((event) => event.type == TransportEventType.connected),
        hasLength(1),
        reason: 'остановленная сессия не публикует новый Connected',
      );

      // Поздний ответ снимка старой сессии не оживает.
      client.managedObjectsGate!.complete();
      client.completePeerConnection();
      await settle();

      // Новый START той же сессии событий не наследует: готовый GATT
      // восстанавливается собственным StartNotify нового поколения.
      await transport.start(launch);
      await pumpUntil(
        () =>
            events
                .where((event) => event.type == TransportEventType.connected)
                .length ==
            2,
        'новый запуск восстанавливается через готовый GATT',
      );
      final connections = events
          .where((event) => event.type == TransportEventType.connected)
          .map((event) => event.connection)
          .toList();
      expect(connections.last.value, isNot(firstConnection.value));
      expect(
        clock.hasPendingTimers,
        isFalse,
        reason: 'таймеры остановленной сессии не сохраняются',
      );
      await transport.stop();
    },
  );

  test(
    'поздний timeout отменённой попытки не блокирует новое подключение',
    () async {
      client.addPeerDevice();
      client.addPeerCharacteristic();
      client.callGates['Connect'] = Deferred();
      await transport.start(launch);
      await pumpUntil(() => client.called('Connect'));

      // Устройство исчезает, пока ответ первого Connect ещё не доставлен.
      client.removePeer();
      client.emit(
        BluezInterfacesRemoved(DBusObjectPath(fakePeerDevicePath), [
          'org.bluez.Device1',
        ]),
      );
      await settle();

      // Поздний timeout старого поколения приходит после удаления: состояние
      // сессии он менять не должен.
      client.callGates['Connect']!.completeError(
        TimeoutException('late Connect reply timed out'),
      );
      // Шлюз моделирует одну операцию: следующий Connect — новый запрос.
      client.callGates.remove('Connect');
      await settle();

      // Устройство появляется снова по тому же пути: новое поколение
      // подключается собственным Connect.
      client.addPeerDevice();
      client.addPeerCharacteristic();
      client.emit(
        BluezInterfacesAdded(DBusObjectPath(fakePeerDevicePath), {
          'org.bluez.Device1': {
            'UUIDs': DBusArray.string(['c0e0a4f0-8d75-4f4a-a111-25a4a8f31932']),
            'Connected': DBusBoolean(false),
          },
        }),
      );
      await pumpUntil(
        () => events.any((event) => event.type == TransportEventType.connected),
        'новое поколение устройства подключается без помех от старой попытки',
      );
      expect(
        client.methodCalls.where((call) => call == 'Connect'),
        hasLength(2),
        reason: 'два поколения устройства — два независимых Connect',
      );
      await transport.stop();
    },
  );

  test(
    'a discovered peer connects and reports Connected before Received',
    () async {
      await startTransport();

      expect(events.first.type, TransportEventType.connected);
      expect(events.first.connection.value, startsWith('central:1:'));

      // A HELLO-sized packet crosses the minimum ATT MTU as fragments.
      final packet = Uint8List.fromList(List.generate(120, (i) => i & 0xFF));
      for (final frame in BleFrames.split(packet)) {
        client.peerNotify(frame);
      }
      await pumpUntil(
        () => events.any((event) => event.type == TransportEventType.received),
      );
      final received = events
          .where((event) => event.type == TransportEventType.received)
          .toList();
      expect(received, hasLength(1));
      expect(received.single.data, packet);
      // Connected is the first event of this link; Received follows it.
      expect(
        events.indexOf(
          events.firstWhere((e) => e.type == TransportEventType.connected),
        ),
        lessThan(events.indexOf(received.single)),
      );
    },
  );

  Future<void> peerWrites(Uint8List packet) async {
    final characteristic = client.registeredObjects
        .whereType<MeshGattCharacteristic>()
        .single;
    for (final frame in BleFrames.split(packet)) {
      final reply = await characteristic.handleMethodCall(
        DBusMethodCall(
          sender: null,
          interface: 'org.bluez.GattCharacteristic1',
          name: 'WriteValue',
          values: [
            DBusArray.byte(frame),
            DBusDict.stringVariant({
              'device': DBusObjectPath(fakePeerDevicePath),
            }),
          ],
        ),
      );
      expect(reply, isA<DBusMethodSuccessResponse>());
    }
  }

  test('incoming writes preserve an established central link', () async {
    await startTransport();
    final connection = events.first.connection;
    final packet = Uint8List.fromList(List.generate(120, (i) => i));
    await peerWrites(packet);
    expect(
      events.where((event) => event.type == TransportEventType.connected),
      hasLength(1),
    );
    expect(
      events.where((event) => event.type == TransportEventType.disconnected),
      isEmpty,
    );
    final received = events.lastWhere(
      (event) => event.type == TransportEventType.received,
    );
    expect(received.connection, connection);
    expect(received.data, packet);
    await transport.send(connection, packet);
    await transport.stop();
  });

  test(
    'late StartNotify preserves an already receiving peripheral link',
    () async {
      client.addPeerDevice();
      client.addPeerCharacteristic();
      client.callGates['StartNotify'] = Deferred();
      await transport.start(launch);
      await pumpUntil(() => client.called('StartNotify'));
      final packet = Uint8List.fromList(List.generate(40, (i) => i));
      await peerWrites(packet);
      final connection = events.first.connection;
      expect(connection.value, startsWith('peripheral:'));
      client.callGates['StartNotify']!.complete();
      await settle();
      expect(
        events.where((event) => event.type == TransportEventType.connected),
        hasLength(1),
      );
      expect(
        events.where((event) => event.type == TransportEventType.disconnected),
        isEmpty,
      );
      await peerWrites(packet);
      expect(events.last.connection, connection);
      await transport.stop();
    },
  );

  test('a disconnected central peer retries without a changed UUID', () async {
    await startTransport();
    final first = events.first.connection;
    client.emit(
      BluezPropertiesChanged(
        DBusObjectPath(fakePeerDevicePath),
        'org.bluez.Device1',
        {'Connected': DBusBoolean(false)},
      ),
    );
    await pumpUntil(
      () =>
          events.any((event) => event.type == TransportEventType.disconnected),
    );
    clock.elapse(const Duration(seconds: 3));
    await pumpUntil(
      () =>
          events
              .where((event) => event.type == TransportEventType.connected)
              .length ==
          2,
    );
    expect(events.last.connection.value, isNot(first.value));
    await transport.stop();
  });

  test('STOP cancels reconnect scheduled by a physical disconnect', () async {
    await startTransport();
    client.emit(
      BluezPropertiesChanged(
        DBusObjectPath(fakePeerDevicePath),
        'org.bluez.Device1',
        {'Connected': DBusBoolean(false)},
      ),
    );
    await pumpUntil(
      () =>
          events.any((event) => event.type == TransportEventType.disconnected),
    );
    await transport.stop();
    clock.elapse(const Duration(seconds: 30));
    await settle();
    expect(client.methodCalls.where((call) => call == 'Connect'), hasLength(1));
  });

  test('a reconnect to the same path opens a new link with a new ID', () async {
    await startTransport();
    final firstPath = fakePeerDevicePath;

    // The peer disappears and comes back on the same D-Bus path.
    client.removePeer();
    client.emit(
      BluezInterfacesRemoved(DBusObjectPath(fakePeerDevicePath), [
        'org.bluez.Device1',
      ]),
    );
    await pumpUntil(
      () => events.any((e) => e.type == TransportEventType.disconnected),
    );

    client.addPeerDevice();
    client.addPeerCharacteristic();
    client.emit(
      BluezInterfacesAdded(DBusObjectPath(fakePeerDevicePath), {
        'org.bluez.Device1': {
          'UUIDs': DBusArray.string(['c0e0a4f0-8d75-4f4a-a111-25a4a8f31932']),
          'Connected': DBusBoolean(false),
        },
      }),
    );
    await pumpUntil(
      () =>
          events.where((e) => e.type == TransportEventType.connected).length ==
          2,
      'the peer must reconnect',
    );

    final connections = events
        .where((event) => event.type == TransportEventType.connected)
        .map((event) => event.connection)
        .toList();
    expect(connections, hasLength(2));
    expect(
      connections[1].value,
      isNot(connections[0].value),
      reason: 'a reused path must not reuse the old link identity',
    );
    expect(connections[0].value, contains(firstPath));

    // Bytes of the retired link cannot be injected into the new one: a lone
    // continuation frame with no assembler start is rejected on the new link.
    final oldContinuation = Uint8List(14);
    oldContinuation[0] = BleFrames.magic;
    oldContinuation[1] = BleFrames.version;
    final header = ByteData.sublistView(oldContinuation);
    header.setUint32(2, 100);
    header.setUint32(6, 10);
    client.peerNotify(oldContinuation);
    await pumpUntil(
      () => events.any((e) => e.type == TransportEventType.sendFailed),
      'the stale fragment must fail on the new link, not assemble',
    );
    expect(events.where((e) => e.type == TransportEventType.received), isEmpty);
    // Reconnect cycles must not accumulate dead link objects.
    expect(transport.heldLinks, 1, reason: 'only the fresh link is held');
  });

  test('STOP during a send aborts the remaining fragments', () async {
    await startTransport();
    final connection = events.first.connection;
    final packet = Uint8List.fromList(List.generate(120, (i) => i & 0xFF));
    client.callGates['WriteValue'] = Deferred();

    final sendFuture = transport.send(connection, packet);
    await pumpUntil(
      () => client.called('WriteValue'),
      'the first fragment must start',
    );

    await transport.stop();
    expect(client.methodCalls, contains('StopDiscovery'));
    expect(client.methodCalls, contains('UnregisterAdvertisement'));
    expect(client.methodCalls, contains('UnregisterApplication'));
    expect(client.unregisteredObjects, hasLength(4));
    expect(client.closed, isTrue);

    client.callGates['WriteValue']!.complete();
    await expectLater(sendFuture, throwsStateError);
    expect(
      client.methodCalls.where((call) => call == 'WriteValue'),
      hasLength(1),
      reason: 'no further fragment may be written after the stop',
    );
  });

  test(
    'the send budget finishes the wait while the reply is still held',
    () async {
      await startTransport();
      final connection = events.first.connection;
      final packet = Uint8List.fromList(List.generate(120, (i) => i & 0xFF));
      client.callGates['WriteValue'] = Deferred();

      final sendFuture = transport.send(connection, packet);
      await pumpUntil(() => client.called('WriteValue'));

      // The deadline finishes the send even though the D-Bus reply is still
      // hanging in the gate: releasing it is not a precondition.
      clock.elapse(const Duration(seconds: 8));
      await expectLater(sendFuture, throwsA(isA<TimeoutException>()));
      expect(
        client.methodCalls.where((call) => call == 'WriteValue'),
        hasLength(1),
        reason: 'after the budget no further fragment may start',
      );

      client.callGates['WriteValue']!.complete();
      await pumpUntil(
        () =>
            client.methodCalls.where((call) => call == 'WriteValue').length ==
            1,
      );
    },
  );

  test('R1: a link is addressed by the textual connection id', () async {
    await startTransport();
    final original = events.first.connection;

    // The FFI boundary rebuilds ConnectionId from the string: the new object
    // must still reach the open link.
    final restored = ConnectionId(original.value);
    final packet = Uint8List.fromList(List.generate(60, (i) => i & 0xFF));
    await transport.send(restored, packet);
    expect(client.methodCalls, contains('WriteValue'));

    await expectLater(
      transport.send(
        ConnectionId('central:999:/org/bluez/hci0/dev_UNKNOWN'),
        packet,
      ),
      throwsStateError,
      reason: 'a different textual id must not address the link',
    );
  });

  test(
    'R3: a peripheral send works while the start is still finishing',
    () async {
      client.callGates['StartDiscovery'] = Deferred();
      final startFuture = transport.start(launch);
      await pumpUntil(
        () => client.called('StartDiscovery'),
        'the start must hang on discovery',
      );
      final characteristic = client.registeredObjects
          .whereType<MeshGattCharacteristic>()
          .single;

      await characteristic.handleMethodCall(
        DBusMethodCall(
          sender: null,
          interface: 'org.bluez.GattCharacteristic1',
          name: 'StartNotify',
        ),
      );
      final packet = Uint8List.fromList(List.generate(40, (i) => i & 0xFF));
      final frames = BleFrames.split(packet, mtu: 100).toList();
      await characteristic.handleMethodCall(
        DBusMethodCall(
          sender: null,
          interface: 'org.bluez.GattCharacteristic1',
          name: 'WriteValue',
          values: [
            DBusArray.byte(frames.first),
            DBusDict.stringVariant({
              'device': DBusObjectPath('/org/bluez/hci0/dev_PEER_EARLY'),
            }),
          ],
        ),
      );
      await pumpUntil(
        () => events.any((event) => event.type == TransportEventType.connected),
        'the early peripheral link must be published during the start',
      );

      // The peer HELLO arrives while StartDiscovery is still hanging: it must
      // be sent, not rejected as stale.
      await transport.send(events.first.connection, packet);
      expect(
        events.lastWhere((e) => e.type == TransportEventType.received).data,
        packet,
      );

      client.callGates['StartDiscovery']!.complete();
      await startFuture;
    },
  );

  test('R4: a torn-down connect attempt publishes no Connected', () async {
    client.addPeerDevice();
    client.addPeerCharacteristic();
    client.callGates['StartNotify'] = Deferred();
    await transport.start(launch);
    await pumpUntil(
      () => client.called('StartNotify'),
      'the attempt must hang on StartNotify',
    );

    // The peer disappears while StartNotify is still pending.
    client.removePeer();
    client.emit(
      BluezInterfacesRemoved(DBusObjectPath(fakePeerDevicePath), [
        'org.bluez.Device1',
      ]),
    );
    client.callGates['StartNotify']!.complete();
    await settle();
    expect(
      events.where((e) => e.type == TransportEventType.connected),
      isEmpty,
      reason: 'the cancelled attempt must not publish a link',
    );

    // A fresh attempt of the same path is a new generation and succeeds.
    client.addPeerDevice();
    client.addPeerCharacteristic();
    client.emit(
      BluezInterfacesAdded(DBusObjectPath(fakePeerDevicePath), {
        'org.bluez.Device1': {
          'UUIDs': DBusArray.string(['c0e0a4f0-8d75-4f4a-a111-25a4a8f31932']),
          'Connected': DBusBoolean(false),
        },
      }),
    );
    await pumpUntil(
      () => events.any((event) => event.type == TransportEventType.connected),
      'the new attempt of the same path succeeds',
    );
    expect(events.first.connection.value, startsWith('central:1:'));
  });

  test(
    'R6: connect failures stay diagnosable without fake SendFailed',
    () async {
      client.addPeerDevice();
      client.addPeerCharacteristic();
      client.callErrors['StartNotify'] = StateError(
        'право на notify отклонено',
      );
      await transport.start(launch);
      await pumpUntil(
        () => transport.diagnostics.join(' ').contains('право на notify'),
        'the connect failure cause must stay observable',
      );
      expect(events, isEmpty, reason: 'no link, no events');
    },
  );

  test(
    'R6: a second Peripheral peer is rejected without a link or buffer',
    () async {
      await startTransport(withPeer: false);
      final characteristic = client.registeredObjects
          .whereType<MeshGattCharacteristic>()
          .single;

      final packet = Uint8List.fromList(List.generate(40, (i) => i & 0xFF));
      final frame = BleFrames.split(packet, mtu: 100).first;
      Future<DBusMethodResponse> write(String device) =>
          characteristic.handleMethodCall(
            DBusMethodCall(
              sender: null,
              interface: 'org.bluez.GattCharacteristic1',
              name: 'WriteValue',
              values: [
                DBusArray.byte(frame),
                DBusDict.stringVariant({'device': DBusObjectPath(device)}),
              ],
            ),
          );

      final first = await write('/org/bluez/hci0/dev_PER_A');
      expect(first, isA<DBusMethodSuccessResponse>());
      await pumpUntil(
        () => events.any((e) => e.type == TransportEventType.connected),
      );

      final second = await write('/org/bluez/hci0/dev_PER_B');
      expect(
        second,
        isNot(isA<DBusMethodSuccessResponse>()),
        reason: 'the second peripheral peer is rejected',
      );
      await settle();
      expect(
        events.where((e) => e.type == TransportEventType.connected),
        hasLength(1),
        reason: 'only one peripheral link exists',
      );
      expect(transport.heldLinks, 1, reason: 'no second link object or buffer');
    },
  );

  test('a partial start failure still releases what was registered', () async {
    client.addPeerDevice();
    client.callErrors['RegisterAdvertisement'] = StateError(
      'реклама отвергнута',
    );

    await expectLater(transport.start(launch), throwsStateError);
    // The repository-driven stop closes the probe bus of the failed launch.
    await transport.stop();

    expect(client.methodCalls, contains('RegisterApplication'));
    expect(
      client.methodCalls,
      isNot(contains('StartDiscovery')),
      reason: 'the failure happened before discovery',
    );
    expect(
      client.methodCalls,
      contains('UnregisterApplication'),
      reason: 'the registered application must be released',
    );
    expect(client.unregisteredObjects, hasLength(4));
    expect(client.closed, isTrue, reason: 'the failed launch closes its bus');
    expect(events, isEmpty, reason: 'a failed start emits no events');
  });

  test('a cleanup failure of stop is reported, not swallowed', () async {
    await startTransport();
    client.callErrors['UnregisterApplication'] = StateError(
      'GattManager отверг',
    );

    await expectLater(transport.stop(), throwsA(isA<BleLifecycleException>()));
    // The remaining release actions still ran despite the failure.
    expect(client.methodCalls, contains('UnregisterAdvertisement'));
    expect(client.unregisteredObjects, hasLength(4));
    expect(client.closed, isTrue);
  });

  test(
    'peripheral writes open a link and deliver the assembled packet',
    () async {
      await startTransport(withPeer: false);
      final characteristic = client.registeredObjects
          .whereType<MeshGattCharacteristic>()
          .single;

      final packet = Uint8List.fromList(List.generate(60, (i) => i & 0xFF));
      final frames = BleFrames.split(packet, mtu: 100).toList();
      var response = await characteristic.handleMethodCall(
        DBusMethodCall(
          sender: null,
          interface: 'org.bluez.GattCharacteristic1',
          name: 'WriteValue',
          values: [
            DBusArray.byte(frames.first),
            DBusDict.stringVariant({
              'device': DBusObjectPath('/org/bluez/hci0/dev_PEER_PER'),
              'mtu': DBusUint16(100),
            }),
          ],
        ),
      );
      expect(response, isA<DBusMethodSuccessResponse>());
      await pumpUntil(
        () => events.any((e) => e.type == TransportEventType.connected),
      );
      expect(events.first.type, TransportEventType.connected);
      expect(events.first.connection.value, startsWith('peripheral:1:'));

      for (final frame in frames.skip(1)) {
        response = await characteristic.handleMethodCall(
          DBusMethodCall(
            sender: null,
            interface: 'org.bluez.GattCharacteristic1',
            name: 'WriteValue',
            values: [DBusArray.byte(frame), DBusDict.stringVariant({})],
          ),
        );
        expect(response, isA<DBusMethodSuccessResponse>());
      }
      await pumpUntil(
        () => events.any((e) => e.type == TransportEventType.received),
      );
      final received = events.lastWhere(
        (e) => e.type == TransportEventType.received,
      );
      expect(received.data, packet);
      expect(received.connection, events.first.connection);

      // The outbound peripheral direction uses the negotiated MTU.
      final reply = Uint8List.fromList(List.generate(100, (i) => i & 0xFF));
      await characteristic.handleMethodCall(
        DBusMethodCall(
          sender: null,
          interface: 'org.bluez.GattCharacteristic1',
          name: 'StartNotify',
        ),
      );
      await transport.send(events.first.connection, reply);
      expect(
        client.registeredObjects
            .whereType<MeshGattCharacteristic>()
            .single
            .notifying,
        isTrue,
        reason: 'the outbound peripheral direction uses the notifying link',
      );
    },
  );

  test('a peripheral StopNotify retires the link with Disconnected', () async {
    await startTransport(withPeer: false);
    final characteristic = client.registeredObjects
        .whereType<MeshGattCharacteristic>()
        .single;

    await characteristic.handleMethodCall(
      DBusMethodCall(
        sender: null,
        interface: 'org.bluez.GattCharacteristic1',
        name: 'WriteValue',
        values: [
          DBusArray.byte(_firstFragment()),
          DBusDict.stringVariant({
            'device': DBusObjectPath('/org/bluez/hci0/dev_PEER_PER'),
          }),
        ],
      ),
    );
    await pumpUntil(
      () => events.any((e) => e.type == TransportEventType.connected),
    );

    await characteristic.handleMethodCall(
      DBusMethodCall(
        sender: null,
        interface: 'org.bluez.GattCharacteristic1',
        name: 'StopNotify',
      ),
    );
    await pumpUntil(
      () => events.any((e) => e.type == TransportEventType.disconnected),
    );
    final disconnected = events.lastWhere(
      (e) => e.type == TransportEventType.disconnected,
    );
    expect(disconnected.connection, events.first.connection);
  });

  test(
    'a resolved peer without the mesh characteristic is polled a bounded number of times',
    () async {
      client.addPeerDevice(servicesResolved: true);

      await transport.start(launch);
      // The start scan plus the first attempt poll; the attempt breaks on
      // ServicesResolved instead of waiting the whole deadline.
      await pumpUntil(
        () =>
            client.methodCalls
                .where((call) => call == 'GetManagedObjects')
                .length >=
            2,
      );
      int polls() => client.methodCalls
          .where((call) => call == 'GetManagedObjects')
          .length;
      // Wait until each attempt has actually scheduled its retry gate before
      // advancing fake time: short-lived snapshot deadlines are not gates.
      await pumpUntil(
        () => transport.centralRetryGatePending,
        'the first attempt must schedule its retry gate',
      );
      clock.elapse(const Duration(seconds: 3));
      await pumpUntil(
        () => transport.centralRetryGatePending,
        'the second attempt must schedule its retry gate',
      );
      clock.elapse(const Duration(seconds: 3));
      await pumpUntil(
        () => transport.diagnostics.any(
          (message) => message.contains('central retry limit reached'),
        ),
      );
      final plateau = polls();
      expect(
        plateau,
        lessThan(12),
        reason: 'the wait must break on ServicesResolved',
      );
      clock.elapse(const Duration(seconds: 30));
      await settle();
      expect(
        polls(),
        plateau,
        reason: 'retries are bounded: no further polls after the limit',
      );
      expect(
        events.where((event) => event.type == TransportEventType.connected),
        isEmpty,
        reason: 'no Connected without the mesh characteristic',
      );
      expect(client.methodCalls, isNot(contains('StartNotify')));
      await transport.stop();
    },
  );

  test(
    'a characteristic that appears once ServicesResolved flips still connects',
    () async {
      client.addPeerDevice(servicesResolved: false);
      await transport.start(launch);
      // The first attempt poll sees neither the characteristic nor the
      // resolution and schedules a controlled 250 ms wait.
      await pumpUntil(
        () =>
            client.methodCalls
                .where((call) => call == 'GetManagedObjects')
                .length >=
            2,
      );
      client.addPeerCharacteristic();
      client.objects[DBusObjectPath(
        fakePeerDevicePath,
      )]?['org.bluez.Device1']?['ServicesResolved'] = DBusBoolean(
        true,
      );
      // The attempt's in-flight snapshot predates the flip: its next
      // controlled wait re-polls the tree, which now holds the
      // characteristic, and the peer connects.
      for (var round = 0; round < 6; round++) {
        clock.elapse(const Duration(seconds: 1));
        await settle();
        if (events.any((event) => event.type == TransportEventType.connected)) {
          break;
        }
      }
      await pumpUntil(
        () => events.any((event) => event.type == TransportEventType.connected),
        'the late characteristic must complete the connection',
      );
      expect(events.first.type, TransportEventType.connected);
      await transport.stop();
    },
  );

  test(
    'a failed StartNotify publishes no Connected and stays diagnosable',
    () async {
      client.addPeerDevice();
      client.addPeerCharacteristic();
      client.callErrors['StartNotify'] = StateError('permission rejected');

      await transport.start(launch);
      await pumpUntil(() => client.methodCalls.contains('StartNotify'));
      await settle();

      expect(
        events,
        isEmpty,
        reason: 'Connected requires a successful StartNotify',
      );
      expect(transport.diagnostics.join('\n'), contains('permission rejected'));
      await transport.stop();
    },
  );

  test(
    'STOP during the services wait finishes promptly and publishes no Connected',
    () async {
      client.addPeerDevice(servicesResolved: false);
      await transport.start(launch);
      expect(client.methodCalls, contains('StartDiscovery'));

      await transport.stop().timeout(const Duration(seconds: 2));
      await settle();

      expect(client.closed, isTrue);
      expect(
        clock.hasPendingTimers,
        isFalse,
        reason: 'the services wait must be cancelled together with the session',
      );
      expect(
        events.where((event) => event.type == TransportEventType.connected),
        isEmpty,
        reason: 'the invalidated attempt must not publish Connected',
      );
    },
  );

  test(
    'a StopDiscovery timeout is logged as an unconfirmed release and the bus still closes',
    () async {
      final dir = Directory.systemTemp.createTempSync(
        'sentinel-diag-transport',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      NetworkDiagnostics.configure('${dir.path}/network_diagnostics.log');

      await startTransport();
      client.callErrors['StopDiscovery'] = TimeoutException(
        'discovery stop timed out',
        const Duration(seconds: 8),
      );

      await expectLater(
        transport.stop(),
        throwsA(isA<BleLifecycleException>()),
      );
      expect(
        client.closed,
        isTrue,
        reason: 'the owned bus closes even when a cleanup step failed',
      );
      await NetworkDiagnostics.flush();
      final log = File(
        '${dir.path}/network_diagnostics.log',
      ).readAsStringSync();
      expect(log, contains('stop.discovery.timeout'));
      expect(log, contains('release unconfirmed'));
    },
  );

  test('three ordinary START/STOP cycles stay bounded', () async {
    for (var cycle = 1; cycle <= 3; cycle++) {
      // Count only the Connected of this generation: a flag over all
      // events would stay true from the previous cycle.
      final connectedBefore = events
          .where((event) => event.type == TransportEventType.connected)
          .length;
      client.addPeerDevice();
      client.addPeerCharacteristic();
      await transport.start(launch);
      await pumpUntil(
        () =>
            events
                .where((event) => event.type == TransportEventType.connected)
                .length >
            connectedBefore,
        'cycle $cycle must connect its own generation',
      );
      expect(transport.heldLinks, 1);
      await transport.stop();
      expect(transport.heldLinks, 0, reason: 'cycle $cycle releases its links');
    }
    expect(client.closeCalls, 3, reason: 'every generation closes its own bus');
    expect(
      client.methodCalls.where((call) => call == 'StartDiscovery'),
      hasLength(3),
    );
    expect(
      client.methodCalls.where((call) => call == 'StopDiscovery'),
      hasLength(3),
    );
  });

  test('stop releases only its own discovery session', () async {
    await startTransport();
    client.objects[DBusObjectPath(
      fakeAdapterPath,
    )]?['org.bluez.Device1']?['Discovering'] = DBusBoolean(
      true,
    );

    await transport.stop();

    expect(
      client.methodCalls.where((call) => call == 'StopDiscovery'),
      hasLength(1),
      reason: 'one StopDiscovery releases our own session only',
    );
    expect(
      client.setProperties.where((change) => change.$2 == 'Powered'),
      isEmpty,
      reason: 'stop must not touch the adapter power of other clients',
    );
  });
}

Uint8List _firstFragment() {
  final packet = Uint8List.fromList(List.generate(40, (i) => i & 0xFF));
  return BleFrames.split(packet, mtu: 100).first;
}
