import 'dart:async';

import 'package:dbus/dbus.dart';

import 'aurora_bluez_gatt.dart';

final class BluezInterfacesAdded extends BluezSignal {
  const BluezInterfacesAdded(this.path, this.interfacesAndProperties);

  final DBusObjectPath path;
  final Map<String, Map<String, DBusValue>> interfacesAndProperties;
}

final class BluezInterfacesRemoved extends BluezSignal {
  const BluezInterfacesRemoved(this.path, this.interfaces);

  final DBusObjectPath path;
  final List<String> interfaces;
}

final class BluezPropertiesChanged extends BluezSignal {
  const BluezPropertiesChanged(
    this.path,
    this.interface,
    this.changedProperties,
  );

  final DBusObjectPath path;
  final String interface;
  final Map<String, DBusValue> changedProperties;
}

sealed class BluezSignal {
  const BluezSignal();
}

/// Managed-object snapshot of one BlueZ ObjectManager query.
typedef BluezObjects = Map<DBusObjectPath, Map<String, Map<String, DBusValue>>>;

/// Narrow D-Bus seam used by the Aurora transport. Tests substitute the
/// interface; production talks to the real system bus with BlueZ.
abstract interface class BluezClient {
  Future<BluezObjects> getManagedObjects();

  /// BlueZ mesh methods have no reply payload; failures surface as exceptions.
  Future<void> callMethod(
    DBusObjectPath path,
    String interface,
    String method,
    List<DBusValue> values,
  );

  Future<DBusValue> getProperty(
    DBusObjectPath path,
    String interface,
    String name,
  );

  Future<void> setProperty(
    DBusObjectPath path,
    String interface,
    String name,
    DBusValue value,
  );

  Stream<BluezSignal> get signals;

  Future<void> registerObject(MeshBluezObject object);

  Future<void> unregisterObject(MeshBluezObject object);

  Future<void> close();
}

/// Production client over the real system D-Bus bus.
final class SystemBluezClient implements BluezClient {
  SystemBluezClient({this.callTimeout = const Duration(seconds: 8)})
    : _bus = DBusClient.system();

  /// Per-call reply timeout. A timeout does not prove the system call
  /// failed: the result stays indefinite and must stay observable.
  final Duration callTimeout;

  final DBusClient _bus;
  late final DBusRemoteObjectManager _manager = DBusRemoteObjectManager(
    _bus,
    name: 'org.bluez',
    path: DBusObjectPath('/'),
  );

  @override
  Future<BluezObjects> getManagedObjects() => _manager.getManagedObjects();

  @override
  Future<void> callMethod(
    DBusObjectPath path,
    String interface,
    String method,
    List<DBusValue> values,
  ) async {
    // Await explicitly: returning the typed D-Bus Future through Future<void>
    // preserves its runtime result type and breaks void catchError handlers.
    await _bus
        .callMethod(
          destination: 'org.bluez',
          path: path,
          interface: interface,
          name: method,
          values: values,
          replySignature: DBusSignature(''),
        )
        .timeout(callTimeout);
  }

  @override
  Future<DBusValue> getProperty(
    DBusObjectPath path,
    String interface,
    String name,
  ) {
    final object = DBusRemoteObject(_bus, name: 'org.bluez', path: path);
    return object.getProperty(interface, name).timeout(callTimeout);
  }

  @override
  Future<void> setProperty(
    DBusObjectPath path,
    String interface,
    String name,
    DBusValue value,
  ) {
    final object = DBusRemoteObject(_bus, name: 'org.bluez', path: path);
    return object.setProperty(interface, name, value).timeout(callTimeout);
  }

  @override
  Stream<BluezSignal> get signals async* {
    await for (final signal in _manager.signals) {
      final converted = _convertSignal(signal);
      if (converted != null) yield converted;
    }
  }

  BluezSignal? _convertSignal(DBusSignal signal) {
    if (signal is DBusObjectManagerInterfacesAddedSignal) {
      return BluezInterfacesAdded(
        signal.changedPath,
        signal.interfacesAndProperties,
      );
    }
    if (signal is DBusObjectManagerInterfacesRemovedSignal) {
      return BluezInterfacesRemoved(signal.changedPath, signal.interfaces);
    }
    if (signal is DBusPropertiesChangedSignal) {
      return BluezPropertiesChanged(
        signal.path,
        signal.propertiesInterface,
        signal.changedProperties,
      );
    }
    return null;
  }

  @override
  Future<void> registerObject(MeshBluezObject object) =>
      _bus.registerObject(object);

  @override
  Future<void> unregisterObject(MeshBluezObject object) =>
      _bus.unregisterObject(object);

  @override
  Future<void> close() => _bus.close();
}
