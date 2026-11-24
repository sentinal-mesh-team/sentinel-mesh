import 'dart:ffi';
import 'dart:io';
import 'package:path/path.dart' as p;

abstract final class NativeLibraryLoader {
  static DynamicLibrary load() {
    final override = Platform.environment['SENTINEL_CORE_LIBRARY'];
    if (override != null && override.isNotEmpty) {
      return DynamicLibrary.open(override);
    }
    if (Platform.isIOS) {
      return DynamicLibrary.process();
    }

    if (Platform.isWindows) {
      return DynamicLibrary.open('sentinel_core.dll');
    }

    // Aurora installs /usr/share/... as a stable symlink into the app sandbox.
    // Platform.resolvedExecutable is under /opt/app/.../bin, so a sibling
    // ../share path does not point to the packaged library there.
    if (Platform.operatingSystem == 'aurora') {
      return DynamicLibrary.open(
        '/usr/share/ru.sentinelmesh.mobile/lib/libsentinel_core.so',
      );
    }

    if (Platform.isLinux) {
      final executableDir = p.dirname(Platform.resolvedExecutable);

      final libraryPath = p.normalize(
        p.join(
          executableDir,
          '..',
          'share',
          'ru.sentinelmesh.mobile',
          'lib',
          'libsentinel_core.so',
        ),
      );

      return DynamicLibrary.open(libraryPath);
    }

    return DynamicLibrary.open('libsentinel_core.so');
  }
}
