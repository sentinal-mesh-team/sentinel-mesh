#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
library="$root/.build/sentinel/host/libsentinel_core.so"
[[ -s "$library" ]] || { echo "Host library missing: $library" >&2; exit 1; }
dart=${DART:-dart}
command -v "$dart" >/dev/null || { echo "Dart not found: $dart" >&2; exit 1; }
flutter=${FLUTTER:-flutter}
(cd "$root/mobile" && SENTINEL_CORE_LIBRARY="$library" \
  "$dart" --packages=.dart_tool/package_config.json tool/ffi_host_test.dart)
(cd "$root/mobile" && SENTINEL_CORE_LIBRARY="$library" \
  "$dart" --packages=.dart_tool/package_config.json tool/network_ffi_test.dart)
# Статический mesh-стенд: три настоящих Go bridge, B и C — отдельные процессы.
(cd "$root/mobile" && SENTINEL_CORE_LIBRARY="$library" SENTINEL_PEER_DART="$dart" \
  "$flutter" test --no-pub test/static_mesh_chat_ffi_test.dart)
