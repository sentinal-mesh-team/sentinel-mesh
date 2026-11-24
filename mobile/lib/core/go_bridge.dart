import 'dart:ffi';
import 'package:ffi/ffi.dart';
import 'package:mobile/core/native_library_loader.dart';

typedef InitializeNative = Int32 Function(Pointer<Utf8>);
typedef InitializeDart = int Function(Pointer<Utf8>);
typedef ShutdownNative = Int32 Function();
typedef ShutdownDart = int Function();

class GoBridge {
  GoBridge() : _library = NativeLibraryLoader.load() {
    _initialize = _library.lookupFunction<InitializeNative, InitializeDart>(
      'Initialize',
    );
    _shutdown = _library.lookupFunction<ShutdownNative, ShutdownDart>(
      'Shutdown',
    );
  }

  final DynamicLibrary _library;

  late final InitializeDart _initialize;
  late final ShutdownDart _shutdown;
  bool _closed = false;

  void initialize(String path) {
    if (_closed) throw StateError('Go Core is already closed');
    final nativePath = path.toNativeUtf8();

    try {
      final result = _initialize(nativePath);

      if (result != 0) {
        throw StateError('Database initialization failed: $result');
      }
    } finally {
      malloc.free(nativePath);
    }
  }

  void close() {
    if (_closed) return;
    final result = _shutdown();
    if (result != 0) throw StateError('Go Core shutdown failed: $result');
    _closed = true;
  }
}
