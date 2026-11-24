#!/usr/bin/env bash
set -euo pipefail

# Generate the native host with the INSTALLED Aurora SDK, rather than checking
# in a guessed CMake/RPM template for another embedder version. No Dart source,
# Android host, pubspec or application tests are touched by generation.
mobile_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
aurora_flutter=${FLUTTER_AURORA:-}
if [[ -z "$aurora_flutter" ]] && command -v flutter-aurora >/dev/null 2>&1; then
  aurora_flutter=$(command -v flutter-aurora)
fi
if [[ -z "$aurora_flutter" && -x "$HOME/.local/opt/flutter_aurora_linux/bin/flutter" ]]; then
  aurora_flutter="$HOME/.local/opt/flutter_aurora_linux/bin/flutter"
fi
if [[ -z "$aurora_flutter" || ! -x "$aurora_flutter" ]]; then
  printf '%s\n' 'Не найден Flutter для ОС Аврора 3.41.4.' \
    'Укажите FLUTTER_AURORA=/абсолютный/путь/flutter_aurora/bin/flutter.' >&2
  exit 1
fi

cd -- "$mobile_dir"
action=${1:-build}
if [[ $# -gt 0 ]]; then shift; fi
case "$action" in
  prepare|build|run|test|analyze|doctor) ;;
  *) printf '%s\n' 'Использование: bash tool/aurora.sh {prepare|build|run|test|analyze|doctor} [параметры Flutter]' >&2; exit 2 ;;
esac
if [[ "$action" == doctor ]]; then exec "$aurora_flutter" doctor "$@"; fi

if [[ ! -f aurora/CMakeLists.txt ]]; then
  mkdir -p build
  host_dir=$(mktemp -d "$mobile_dir/build/aurora-host.XXXXXX")
  trap 'rm -rf -- "$host_dir"' EXIT
  "$aurora_flutter" create --platforms=aurora --org=ru.sentinelmesh \
    --project-name=mobile --no-pub "$host_dir/mobile"
  mkdir -p aurora
  cp -R -- "$host_dir/mobile/aurora/." aurora/
  printf '%s\n' 'Нативная оболочка aurora/ создана официальным Flutter SDK.'
fi
if [[ "$action" == prepare ]]; then exit 0; fi

pub_mode=${AURORA_PUB_MODE:-online}
case "$pub_mode" in
  online) "$aurora_flutter" pub get ;;
  offline) "$aurora_flutter" pub get --offline ;;
  skip)
    if [[ ! -s .dart_tool/package_config.json ]]; then
      printf '%s\n' 'AURORA_PUB_MODE=skip requires an existing .dart_tool/package_config.json.' >&2
      exit 1
    fi
    ;;
  *)
    printf '%s\n' 'AURORA_PUB_MODE must be online, offline, or skip.' >&2
    exit 2
    ;;
esac
case "$action" in
  build) "$aurora_flutter" build aurora --no-pub "$@" ;;
  run) "$aurora_flutter" run "$@" ;;
  test) "$aurora_flutter" test "$@" ;;
  analyze) "$aurora_flutter" analyze "$@" ;;
esac
