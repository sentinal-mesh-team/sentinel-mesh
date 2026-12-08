import 'dart:async';
import 'dart:typed_data';

import 'package:dbus/dbus.dart';

import '../../core/network_ffi_models.dart';
import 'aurora_bluez_gatt.dart';
import 'ble_frames.dart';

const _bluez = 'org.bluez';
const _adapterInterface = 'org.bluez.Adapter1';
const _deviceInterface = 'org.bluez.Device1';
const _characteristicInterface = 'org.bluez.GattCharacteristic1';

/// Aurora-specific BlueZ transport. Each physical GATT link has its own ID;
/// the NodeID is learned only when Go decodes the opaque HELLO packet.
final class AuroraBluezTransport {
  AuroraBluezTransport(this.onEvent);

  final Future<void> Function(TransportEvent) onEvent;
  DBusClient? _bus;
  DBusRemoteObjectManager? _manager;
  DBusObjectPath? _adapterPath;
  StreamSubscription<DBusSignal>? _signals;
  MeshGattRoot? _root;
  MeshGattService? _service;
  MeshGattCharacteristic? _characteristic;
  MeshAdvertisement? _advertisement;
  DBusObjectPath? _centralDevice;
  DBusObjectPath? _centralCharacteristic;
  String? _peripheralDevice;
  final _centralAssembler = BleFrameAssembler();
  final _peripheralAssembler = BleFrameAssembler();
  bool _started = false;
  bool _connecting = false;
  bool _applicationRegistered = false;
  bool _advertisementRegistered = false;
  bool _discovering = false;
  int _generation = 0;
  int _peripheralMtu = 23;

  static ConnectionId centralId(DBusObjectPath path) =>
      ConnectionId('central:${path.value}');
  static ConnectionId peripheralId(String path) =>
      ConnectionId('peripheral:$path');

  Future<DBusObjectPath> _findAdapter() async {
    final bus = _bus ??= DBusClient.system();
    final manager = _manager ??= DBusRemoteObjectManager(
      bus,
      name: _bluez,
      path: DBusObjectPath('/'),
    );
    final objects = await manager.getManagedObjects().timeout(
      const Duration(seconds: 8),
    );
    for (final entry in objects.entries) {
      if (entry.value.containsKey(_adapterInterface) &&
          entry.value.containsKey('org.bluez.GattManager1') &&
          entry.value.containsKey('org.bluez.LEAdvertisingManager1')) {
        return _adapterPath = entry.key;
      }
    }
    throw StateError('Адаптер Aurora не поддерживает BLE GATT и рекламу');
  }

  Future<bool> isPowered() async {
    final path = _adapterPath ?? await _findAdapter();
    final object = DBusRemoteObject(_bus!, name: _bluez, path: path);
    return (await object.getProperty(_adapterInterface, 'Powered')).asBoolean();
  }

  Future<void> setPowered(bool value) async {
    final path = _adapterPath ?? await _findAdapter();
    final object = DBusRemoteObject(_bus!, name: _bluez, path: path);
    await object
        .setProperty(_adapterInterface, 'Powered', DBusBoolean(value))
        .timeout(const Duration(seconds: 8));
  }

  Future<void> start() async {
    if (_started) return;
    final generation = ++_generation;
    try {
      final adapter = await _findAdapter();
      if (!await isPowered()) {
        throw StateError('Bluetooth выключен в настройках устройства');
      }
      final bus = _bus!;
      _root = MeshGattRoot();
      _service = MeshGattService();
      _characteristic = MeshGattCharacteristic(
        onWrite: (device, frame, mtu) =>
            _receivePeripheral(generation, device, frame, mtu),
        onNotifyChanged: (enabled) {
          if (!enabled) _disconnectPeripheral(generation);
        },
      );
      _advertisement = MeshAdvertisement();
      await bus.registerObject(_root!);
      await bus.registerObject(_service!);
      await bus.registerObject(_characteristic!);
      await bus.registerObject(_advertisement!);
      await _call(adapter, 'org.bluez.GattManager1', 'RegisterApplication', [
        DBusObjectPath(meshRootPath),
        DBusDict.stringVariant({}),
      ]);
      _applicationRegistered = true;
      await _call(
        adapter,
        'org.bluez.LEAdvertisingManager1',
        'RegisterAdvertisement',
        [DBusObjectPath(meshAdvertisementPath), DBusDict.stringVariant({})],
      );
      _advertisementRegistered = true;
      _started = true;
      _signals = _manager!.signals.listen((signal) {
        unawaited(_onSignal(generation, signal));
      });
      await _call(adapter, _adapterInterface, 'SetDiscoveryFilter', [
        DBusDict.stringVariant({
          'UUIDs': DBusArray.string([meshServiceUuid]),
          'Transport': DBusString('le'),
        }),
      ]);
      await _call(adapter, _adapterInterface, 'StartDiscovery', []);
      _discovering = true;
      final objects = await _manager!.getManagedObjects();
      for (final entry in objects.entries) {
        _considerDevice(generation, entry.key, entry.value[_deviceInterface]);
      }
    } catch (_) {
      await stop();
      rethrow;
    }
  }

  Future<void> _call(
    DBusObjectPath path,
    String interface,
    String method,
    List<DBusValue> values,
  ) async {
    await _bus!
        .callMethod(
          destination: _bluez,
          path: path,
          interface: interface,
          name: method,
          values: values,
          replySignature: DBusSignature(''),
        )
        .timeout(const Duration(seconds: 8));
  }

  bool _current(int generation) => _started && generation == _generation;

  Future<void> _onSignal(int generation, DBusSignal signal) async {
    if (!_current(generation)) return;
    try {
      if (signal is DBusObjectManagerInterfacesAddedSignal) {
        _considerDevice(
          generation,
          signal.changedPath,
          signal.interfacesAndProperties[_deviceInterface],
        );
      } else if (signal is DBusObjectManagerInterfacesRemovedSignal &&
          signal.interfaces.contains(_deviceInterface)) {
        await _deviceGone(generation, signal.changedPath);
      } else if (signal is DBusPropertiesChangedSignal) {
        if (signal.propertiesInterface == _deviceInterface) {
          final connected = signal.changedProperties['Connected'];
          if (connected != null && !connected.asBoolean()) {
            await _deviceGone(generation, signal.path);
          }
          if (signal.changedProperties.containsKey('UUIDs')) {
            _considerDevice(generation, signal.path, signal.changedProperties);
          }
        } else if (signal.propertiesInterface == _characteristicInterface &&
            signal.path == _centralCharacteristic) {
          final value = signal.changedProperties['Value'];
          if (value != null && _centralDevice != null) {
            final packet = _centralAssembler.accept(
              Uint8List.fromList(value.asByteArray().toList()),
            );
            if (packet != null) {
              await onEvent(
                TransportEvent(
                  TransportEventType.received,
                  centralId(_centralDevice!),
                  data: packet,
                ),
              );
            }
          }
        }
      }
    } catch (error) {
      // Bad remote frames affect only their link, never the BlueZ signal loop.
      if (signal.path == _centralCharacteristic && _centralDevice != null) {
        await onEvent(
          TransportEvent(
            TransportEventType.sendFailed,
            centralId(_centralDevice!),
            error: '$error',
          ),
        );
      }
    }
  }

  void _considerDevice(
    int generation,
    DBusObjectPath path,
    Map<String, DBusValue>? properties,
  ) {
    if (!_current(generation) ||
        properties == null ||
        _connecting ||
        _centralDevice != null ||
        _peripheralDevice == path.value)
      return;
    final uuids = properties['UUIDs'];
    if (uuids == null ||
        !uuids.asStringArray().any(
          (uuid) => uuid.toLowerCase() == meshServiceUuid,
        ))
      return;
    _connecting = true;
    unawaited(
      _connectCentral(generation, path).whenComplete(() {
        _connecting = false;
      }),
    );
  }

  Future<void> _connectCentral(int generation, DBusObjectPath device) async {
    try {
      try {
        await _call(device, _deviceInterface, 'Connect', []);
      } on DBusMethodResponseException catch (error) {
        if (!error.toString().contains('AlreadyConnected')) rethrow;
      }
      DBusObjectPath? characteristic;
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (_current(generation) && DateTime.now().isBefore(deadline)) {
        final objects = await _manager!.getManagedObjects();
        for (final entry in objects.entries) {
          if (entry.key.value.startsWith('${device.value}/') &&
              entry.value[_characteristicInterface]?['UUID']
                      ?.asString()
                      .toLowerCase() ==
                  meshPacketUuid) {
            characteristic = entry.key;
            break;
          }
        }
        if (characteristic != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (!_current(generation) || characteristic == null) {
        throw TimeoutException('GATT сервис соседа не найден');
      }
      await _call(characteristic, _characteristicInterface, 'StartNotify', []);
      _centralDevice = device;
      _centralCharacteristic = characteristic;
      await onEvent(
        TransportEvent(TransportEventType.connected, centralId(device)),
      );
    } catch (error) {
      if (_current(generation)) {
        await onEvent(
          TransportEvent(
            TransportEventType.sendFailed,
            centralId(device),
            error: '$error',
          ),
        );
      }
    }
  }

  Future<void> _receivePeripheral(
    int generation,
    String device,
    Uint8List frame,
    int mtu,
  ) async {
    if (!_current(generation)) return;
    if (_peripheralDevice != null && _peripheralDevice != device) {
      throw StateError('Peripheral link limit reached');
    }
    if (_peripheralDevice == null) {
      _peripheralDevice = device;
      await onEvent(
        TransportEvent(TransportEventType.connected, peripheralId(device)),
      );
    }
    _peripheralMtu = mtu.clamp(23, BleFrames.maxAttMtu);
    final packet = _peripheralAssembler.accept(frame);
    if (packet != null) {
      await onEvent(
        TransportEvent(
          TransportEventType.received,
          peripheralId(device),
          data: packet,
        ),
      );
    }
  }

  Future<void> _deviceGone(int generation, DBusObjectPath device) async {
    if (!_current(generation)) return;
    if (_centralDevice == device) {
      _centralDevice = null;
      _centralCharacteristic = null;
      _centralAssembler.reset();
      await onEvent(
        TransportEvent(TransportEventType.disconnected, centralId(device)),
      );
    }
    if (_peripheralDevice == device.value) {
      await _disconnectPeripheral(generation);
    }
  }

  Future<void> _disconnectPeripheral(int generation) async {
    final device = _peripheralDevice;
    if (!_current(generation) || device == null) return;
    _peripheralDevice = null;
    _peripheralAssembler.reset();
    await onEvent(
      TransportEvent(TransportEventType.disconnected, peripheralId(device)),
    );
  }

  Future<void> send(ConnectionId connection, Uint8List packet) async {
    if (!_started) throw StateError('BLE transport stopped');
    if (connection.value.startsWith('central:')) {
      final path = _centralCharacteristic;
      if (path == null ||
          connection.value != centralId(_centralDevice!).value) {
        throw StateError('GATT Central link closed');
      }
      for (final frame in BleFrames.split(packet)) {
        await _call(path, _characteristicInterface, 'WriteValue', [
          DBusArray.byte(frame),
          DBusDict.stringVariant({'type': DBusString('request')}),
        ]);
      }
    } else if (connection.value.startsWith('peripheral:') &&
        connection.value == peripheralId(_peripheralDevice ?? '').value) {
      for (final frame in BleFrames.split(packet, mtu: _peripheralMtu)) {
        await _characteristic!.notify(frame);
      }
    } else {
      throw StateError('Unknown BLE connection');
    }
  }

  Future<void> stop() async {
    ++_generation;
    _started = false;
    await _signals?.cancel();
    _signals = null;
    final bus = _bus;
    final adapter = _adapterPath;
    if (bus != null && adapter != null) {
      if (_discovering) {
        try {
          await _call(adapter, _adapterInterface, 'StopDiscovery', []);
        } catch (_) {}
      }
      if (_advertisementRegistered) {
        try {
          await _call(
            adapter,
            'org.bluez.LEAdvertisingManager1',
            'UnregisterAdvertisement',
            [DBusObjectPath(meshAdvertisementPath)],
          );
        } catch (_) {}
      }
      if (_applicationRegistered) {
        try {
          await _call(
            adapter,
            'org.bluez.GattManager1',
            'UnregisterApplication',
            [DBusObjectPath(meshRootPath)],
          );
        } catch (_) {}
      }
    }
    if (bus != null) {
      for (final object in [_advertisement, _characteristic, _service, _root]) {
        if (object != null) await bus.unregisterObject(object);
      }
      await bus.close();
    }
    _bus = null;
    _manager = null;
    _adapterPath = null;
    _root = null;
    _service = null;
    _characteristic = null;
    _advertisement = null;
    _centralDevice = null;
    _centralCharacteristic = null;
    _peripheralDevice = null;
    _centralAssembler.reset();
    _peripheralAssembler.reset();
    _applicationRegistered = false;
    _advertisementRegistered = false;
    _discovering = false;
  }
}
