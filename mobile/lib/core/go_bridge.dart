import 'dart:ffi';
import 'package:ffi/ffi.dart';
import 'package:mobile/core/native_library_loader.dart';
import 'package:mobile/core/network_bridge.dart';
import 'package:mobile/core/network_ffi_models.dart';

typedef InitializeNative = Int32 Function(Pointer<Utf8>);
typedef InitializeDart = int Function(Pointer<Utf8>);
typedef ShutdownNative = Int32 Function();
typedef ShutdownDart = int Function();
typedef GetLocalProfileNative =
    Int32 Function(Pointer<Pointer<Utf8>>, Pointer<Pointer<Utf8>>);
typedef GetLocalProfileDart =
    int Function(Pointer<Pointer<Utf8>>, Pointer<Pointer<Utf8>>);
typedef UpdateLocalNameNative = Int32 Function(Pointer<Utf8>);
typedef UpdateLocalNameDart = int Function(Pointer<Utf8>);
typedef FreeCStringNative = Void Function(Pointer<Utf8>);
typedef FreeCStringDart = void Function(Pointer<Utf8>);

class GoBridge {
  GoBridge() : _library = NativeLibraryLoader.load() {
    _initialize = _library.lookupFunction<InitializeNative, InitializeDart>(
      'Initialize',
    );
    _shutdown = _library.lookupFunction<ShutdownNative, ShutdownDart>(
      'Shutdown',
    );
    _getLocalProfile = _library
        .lookupFunction<GetLocalProfileNative, GetLocalProfileDart>(
          'GetLocalProfile',
        );
    _updateLocalName = _library
        .lookupFunction<UpdateLocalNameNative, UpdateLocalNameDart>(
          'UpdateLocalName',
        );
    _freeCString = _library.lookupFunction<FreeCStringNative, FreeCStringDart>(
      'FreeCString',
    );
  }

  final DynamicLibrary _library;
  NetworkBridge? _network;
  NetworkBridge get network => _network ??= NetworkBridge(_library);

  /// The chat bridge shares the same loaded library and its lifecycle.
  DynamicLibrary get library => _library;

  late final InitializeDart _initialize;
  late final ShutdownDart _shutdown;
  late final GetLocalProfileDart _getLocalProfile;
  late final UpdateLocalNameDart _updateLocalName;
  late final FreeCStringDart _freeCString;
  bool _closed = false;
  bool _initialized = false;

  void initialize(String path) {
    if (_closed) throw StateError('Go Core is already closed');
    final nativePath = path.toNativeUtf8();

    try {
      final result = _initialize(nativePath);

      if (result != 0) {
        throw StateError('Database initialization failed: $result');
      }
      _initialized = true;
    } finally {
      malloc.free(nativePath);
    }
  }

  ({String id, String name}) getLocalProfile() {
    _checkReady();
    final id = calloc<Pointer<Utf8>>();
    final name = calloc<Pointer<Utf8>>();
    try {
      final result = _getLocalProfile(id, name);
      if (result != 0) throw StateError('GetLocalProfile failed: $result');
      if (id.value == nullptr || name.value == nullptr) {
        throw StateError('GetLocalProfile returned empty pointers');
      }
      return (id: id.value.toDartString(), name: name.value.toDartString());
    } finally {
      if (id.value != nullptr) _freeCString(id.value);
      if (name.value != nullptr) _freeCString(name.value);
      calloc.free(id);
      calloc.free(name);
    }
  }

  void updateLocalName(String value) {
    _checkReady();
    final name = value.toNativeUtf8();
    try {
      final result = _updateLocalName(name);
      if (result != 0) throw StateError('UpdateLocalName failed: $result');
    } finally {
      malloc.free(name);
    }
  }

  void _checkReady() {
    if (_closed || !_initialized) {
      throw StateError('Go Core is not initialized');
    }
  }

  void close() {
    if (_closed) return;
    if (_network?.state == NetworkEngineState.running) {
      throw StateError('Stop the network before closing Go Core');
    }
    _network?.stopPolling();
    final result = _shutdown();
    if (result != 0) throw StateError('Go Core shutdown failed: $result');
    _closed = true;
    _initialized = false;
  }
}
