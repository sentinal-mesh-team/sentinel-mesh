import 'dart:typed_data';

import 'package:dbus/dbus.dart';

const meshServiceUuid = 'c0e0a4f0-8d75-4f4a-a111-25a4a8f31932';
const meshPacketUuid = 'c0e0a4f1-8d75-4f4a-a111-25a4a8f31932';
const meshRootPath = '/ru/sentinelmesh/ble';
const meshServicePath = '$meshRootPath/service0';
const meshPacketPath = '$meshServicePath/char0';
const meshAdvertisementPath = '/ru/sentinelmesh/advertisement0';

const _serviceInterface = 'org.bluez.GattService1';
const _characteristicInterface = 'org.bluez.GattCharacteristic1';
const _advertisementInterface = 'org.bluez.LEAdvertisement1';

/// Properties are supplied both to ObjectManager and to BlueZ GetAll calls.
abstract class MeshBluezObject extends DBusObject {
  MeshBluezObject(super.path, {super.isObjectManager});

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final value = interfacesAndProperties[interface]?[name];
    return value == null
        ? DBusMethodErrorResponse.unknownProperty()
        : DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    final values = interfacesAndProperties[interface];
    return values == null
        ? DBusMethodErrorResponse.unknownInterface()
        : DBusGetAllPropertiesResponse(values);
  }
}

final class MeshGattRoot extends MeshBluezObject {
  MeshGattRoot() : super(DBusObjectPath(meshRootPath), isObjectManager: true);
}

final class MeshGattService extends MeshBluezObject {
  MeshGattService() : super(DBusObjectPath(meshServicePath));

  @override
  Map<String, Map<String, DBusValue>> get interfacesAndProperties => {
    _serviceInterface: {
      'UUID': DBusString(meshServiceUuid),
      'Primary': DBusBoolean(true),
    },
  };

  @override
  List<DBusIntrospectInterface> introspect() => [
    DBusIntrospectInterface(
      _serviceInterface,
      properties: [
        DBusIntrospectProperty(
          'UUID',
          DBusSignature('s'),
          access: DBusPropertyAccess.read,
        ),
        DBusIntrospectProperty(
          'Primary',
          DBusSignature('b'),
          access: DBusPropertyAccess.read,
        ),
      ],
    ),
  ];
}

final class MeshGattCharacteristic extends MeshBluezObject {
  MeshGattCharacteristic({
    required this.onWrite,
    required this.onNotifyChanged,
    this.onNotify,
  }) : super(DBusObjectPath(meshPacketPath));

  final Future<void> Function(String devicePath, Uint8List frame, int mtu)
  onWrite;
  final void Function(bool enabled) onNotifyChanged;

  /// Narrow observable notify boundary: when set, it receives every emitted
  /// notification (bytes, count and order are observable) and replaces the
  /// default D-Bus properties emission. The production transport uses it to
  /// log and forward; without it the default emission applies.
  final Future<void> Function(Uint8List bytes)? onNotify;
  bool notifying = false;
  Uint8List _value = Uint8List(0);

  @override
  Map<String, Map<String, DBusValue>> get interfacesAndProperties => {
    _characteristicInterface: {
      'UUID': DBusString(meshPacketUuid),
      'Service': DBusObjectPath(meshServicePath),
      'Flags': DBusArray.string(['write', 'notify']),
      'Value': DBusArray.byte(_value),
      'Notifying': DBusBoolean(notifying),
    },
  };

  @override
  List<DBusIntrospectInterface> introspect() => [
    DBusIntrospectInterface(
      _characteristicInterface,
      methods: [
        DBusIntrospectMethod(
          'WriteValue',
          args: [
            DBusIntrospectArgument(
              DBusSignature('ay'),
              DBusArgumentDirection.in_,
            ),
            DBusIntrospectArgument(
              DBusSignature('a{sv}'),
              DBusArgumentDirection.in_,
            ),
          ],
        ),
        DBusIntrospectMethod('StartNotify'),
        DBusIntrospectMethod('StopNotify'),
      ],
      properties: [
        DBusIntrospectProperty(
          'UUID',
          DBusSignature('s'),
          access: DBusPropertyAccess.read,
        ),
        DBusIntrospectProperty(
          'Service',
          DBusSignature('o'),
          access: DBusPropertyAccess.read,
        ),
        DBusIntrospectProperty(
          'Flags',
          DBusSignature('as'),
          access: DBusPropertyAccess.read,
        ),
        DBusIntrospectProperty(
          'Value',
          DBusSignature('ay'),
          access: DBusPropertyAccess.read,
        ),
        DBusIntrospectProperty(
          'Notifying',
          DBusSignature('b'),
          access: DBusPropertyAccess.read,
        ),
      ],
    ),
  ];

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) async {
    if (methodCall.interface != _characteristicInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (methodCall.name) {
      case 'WriteValue':
        if (methodCall.signature != DBusSignature('aya{sv}')) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        try {
          final options = methodCall.values[1].asStringVariantDict();
          final device = options['device']?.asObjectPath().value;
          if (device == null) {
            return DBusMethodErrorResponse.invalidArgs('Missing device');
          }
          final mtu = options['mtu']?.asUint16() ?? 23;
          await onWrite(
            device,
            Uint8List.fromList(methodCall.values[0].asByteArray().toList()),
            mtu,
          );
          return DBusMethodSuccessResponse();
        } catch (error) {
          return DBusMethodErrorResponse.failed('$error');
        }
      case 'StartNotify':
      case 'StopNotify':
        notifying = methodCall.name == 'StartNotify';
        onNotifyChanged(notifying);
        await emitPropertiesChanged(
          _characteristicInterface,
          changedProperties: {'Notifying': DBusBoolean(notifying)},
        );
        return DBusMethodSuccessResponse();
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
  }

  Future<void> notify(Uint8List frame) async {
    if (!notifying) throw StateError('No GATT notification subscriber');
    _value = frame;
    final hooked = onNotify;
    if (hooked != null) return hooked(frame);
    await emitPropertiesChanged(
      _characteristicInterface,
      changedProperties: {'Value': DBusArray.byte(frame)},
    );
  }
}

final class MeshAdvertisement extends MeshBluezObject {
  MeshAdvertisement() : super(DBusObjectPath(meshAdvertisementPath));

  @override
  Map<String, Map<String, DBusValue>> get interfacesAndProperties => {
    _advertisementInterface: {
      'Type': DBusString('peripheral'),
      'ServiceUUIDs': DBusArray.string([meshServiceUuid]),
    },
  };

  @override
  List<DBusIntrospectInterface> introspect() => [
    DBusIntrospectInterface(
      _advertisementInterface,
      methods: [DBusIntrospectMethod('Release')],
      properties: [
        DBusIntrospectProperty(
          'Type',
          DBusSignature('s'),
          access: DBusPropertyAccess.read,
        ),
        DBusIntrospectProperty(
          'ServiceUUIDs',
          DBusSignature('as'),
          access: DBusPropertyAccess.read,
        ),
      ],
    ),
  ];

  @override
  Future<DBusMethodResponse> handleMethodCall(
    DBusMethodCall methodCall,
  ) async =>
      methodCall.interface == _advertisementInterface &&
          methodCall.name == 'Release'
      ? DBusMethodSuccessResponse()
      : DBusMethodErrorResponse.unknownMethod();
}
