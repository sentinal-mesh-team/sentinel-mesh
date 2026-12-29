import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:mobile/data/native/aurora_bluez_gatt.dart';
import 'package:mobile/data/native/bluez_client.dart';

import 'fake_transport.dart';

const fakeAdapterPath = '/org/bluez/hci0';
const fakePeerDevicePath = '/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF';
const fakePeerServicePath = '$fakePeerDevicePath/service0020';
const fakePeerCharacteristicPath = '$fakePeerDevicePath/service0020/char0021';

/// D-Bus stand-in for transport tests: managed objects, recorded method
/// calls, controllable signals, per-method hang gates and one-shot errors.
final class FakeBluezClient implements BluezClient {
  FakeBluezClient({bool adapterPowered = true}) {
    objects[DBusObjectPath(fakeAdapterPath)] = {
      'org.bluez.Adapter1': {'Powered': DBusBoolean(adapterPowered)},
      'org.bluez.GattManager1': const {},
      'org.bluez.LEAdvertisingManager1': const {},
    };
  }

  final objects = <DBusObjectPath, Map<String, Map<String, DBusValue>>>{};
  final calls = <(String method, DBusObjectPath path, String interface)>[];
  final registeredObjects = <MeshBluezObject>[];
  final unregisteredObjects = <MeshBluezObject>[];
  final setProperties = <(String interface, String name, DBusValue value)>[];
  final _signals = StreamController<BluezSignal>.broadcast();
  final callGates = <String, Deferred>{};
  final callErrors = <String, Object>{};
  Deferred? managedObjectsGate;
  bool closed = false;
  int closeCalls = 0;
  Object? closeError;

  List<String> get methodCalls => calls.map((call) => call.$1).toList();

  bool called(String method) => calls.any((call) => call.$1 == method);

  @override
  Future<BluezObjects> getManagedObjects() async {
    calls.add((
      'GetManagedObjects',
      DBusObjectPath('/'),
      'org.freedesktop.DBus.ObjectManager',
    ));
    final gate = managedObjectsGate;
    if (gate != null) await gate.future;
    return {
      for (final entry in objects.entries)
        entry.key: {
          for (final inner in entry.value.entries)
            inner.key: Map.of(inner.value),
        },
    };
  }

  /// Models the runtime Future type returned by the real D-Bus library,
  /// even when the caller exposes it through a `Future<void>` interface.
  bool typedMethodReplies = false;

  @override
  Future<void> callMethod(
    DBusObjectPath path,
    String interface,
    String method,
    List<DBusValue> values,
  ) {
    final pending = _callMethod(path, interface, method, values);
    return typedMethodReplies
        ? pending.then<DBusMethodSuccessResponse>(
            (_) => DBusMethodSuccessResponse(),
          )
        : pending;
  }

  Future<void> _callMethod(
    DBusObjectPath path,
    String interface,
    String method,
    List<DBusValue> values,
  ) async {
    calls.add((method, path, interface));
    final gate = callGates[method];
    if (gate != null) await gate.future;
    final error = callErrors.remove(method);
    if (error != null) throw error;
    // Моделирует эффекты BlueZ, на которые опирается транспорт: завершённый
    // Connect оставляет устройство подключённым, принятый StartNotify
    // оставляет характеристику уведомляющей.
    if (method == 'Connect' &&
        objects[path]?.containsKey(_deviceInterface) == true) {
      objects[path]?[_deviceInterface]?['Connected'] = DBusBoolean(true);
    }
    if (method == 'StartNotify' &&
        objects[path]?.containsKey(_characteristicInterface) == true) {
      objects[path]?[_characteristicInterface]?['Notifying'] = DBusBoolean(
        true,
      );
    }
  }

  @override
  Future<DBusValue> getProperty(
    DBusObjectPath path,
    String interface,
    String name,
  ) async {
    calls.add((name, path, interface));
    final value = objects[path]?[interface]?[name];
    if (value == null) {
      throw DBusMethodResponseException(
        DBusMethodErrorResponse.unknownProperty(),
      );
    }
    return value;
  }

  @override
  Future<void> setProperty(
    DBusObjectPath path,
    String interface,
    String name,
    DBusValue value,
  ) async {
    calls.add((name, path, interface));
    setProperties.add((interface, name, value));
    objects[path]?[interface]?[name] = value;
  }

  @override
  Stream<BluezSignal> get signals => _signals.stream;

  @override
  Future<void> registerObject(MeshBluezObject object) async {
    registeredObjects.add(object);
    objects[object.path] = {
      for (final entry in object.interfacesAndProperties.entries)
        entry.key: Map.of(entry.value),
    };
  }

  @override
  Future<void> unregisterObject(MeshBluezObject object) async {
    unregisteredObjects.add(object);
    objects.remove(object.path);
  }

  @override
  Future<void> close() async {
    closeCalls++;
    final error = closeError;
    if (error != null) throw error;
    closed = true;
  }

  void emit(BluezSignal signal) {
    _signals.add(signal);
  }

  /// Adds a remote peer advertising the mesh service UUID.
  void addPeerDevice({
    DBusObjectPath? path,
    bool connected = false,
    bool? servicesResolved,
  }) {
    final devicePath = path ?? DBusObjectPath(fakePeerDevicePath);
    objects[devicePath] = {
      _deviceInterface: {
        'UUIDs': DBusArray.string([
          '0000fef8-0000-1000-8000-00805f9b34fb',
          'c0e0a4f0-8d75-4f4a-a111-25a4a8f31932',
        ]),
        'Connected': DBusBoolean(connected),
        if (servicesResolved != null)
          'ServicesResolved': DBusBoolean(servicesResolved),
      },
    };
  }

  void addPeerCharacteristic() {
    // Полная цепочка принадлежности: сервис Sentinel Mesh под устройством и
    // характеристика пакета под сервисом, с возможностями write и notify и
    // собственным состоянием подписки.
    objects[DBusObjectPath(fakePeerServicePath)] = {
      'org.bluez.GattService1': {
        'UUID': DBusString(meshServiceUuid),
        'Primary': DBusBoolean(true),
      },
    };
    objects[DBusObjectPath(fakePeerCharacteristicPath)] = {
      'org.bluez.GattCharacteristic1': {
        'UUID': DBusString(meshPacketUuid),
        'Flags': DBusArray.string(['write', 'notify']),
        'Notifying': DBusBoolean(false),
      },
    };
  }

  /// Помечает характеристику уведомляющей без вызова StartNotify транспорта:
  /// чужая подписка не может подтвердить собственную.
  void markPeerNotifying() {
    objects[DBusObjectPath(
      fakePeerCharacteristicPath,
    )]?[_characteristicInterface]?['Notifying'] = DBusBoolean(
      true,
    );
  }

  /// Переводит устройство в подключённое состояние без вызова Connect
  /// транспорта — так BlueZ завершает собственное подключение после разрыва.
  void completePeerConnection({bool servicesResolved = true}) {
    final device =
        objects[DBusObjectPath(fakePeerDevicePath)]?[_deviceInterface];
    if (device == null) return;
    device['Connected'] = DBusBoolean(true);
    if (servicesResolved) {
      device['ServicesResolved'] = DBusBoolean(true);
    }
  }

  void removePeer() {
    objects.removeWhere((path, _) => path.value.startsWith(fakePeerDevicePath));
  }

  /// Emulates the neighbor's GATT notification payload on its characteristic.
  void peerNotify(List<int> bytes) {
    emit(
      BluezPropertiesChanged(
        DBusObjectPath(fakePeerCharacteristicPath),
        'org.bluez.GattCharacteristic1',
        {'Value': DBusArray.byte(bytes)},
      ),
    );
  }
}

const _deviceInterface = 'org.bluez.Device1';
const _characteristicInterface = 'org.bluez.GattCharacteristic1';
