#!/usr/bin/env bash
# Host-side discovery. Nothing changes the global sfdk configuration.
set -euo pipefail

aurora_root() {
  cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P
}

aurora_sfdk() {
  if [[ -n "${SFDK:-}" ]]; then
    [[ -x "$SFDK" ]] || { echo "SFDK is not executable: $SFDK" >&2; return 1; }
    printf '%s\n' "$SFDK"
  elif [[ -n "${AURORA_SDK:-}" ]]; then
    [[ -x "$AURORA_SDK/bin/sfdk" ]] || {
      echo "Aurora SDK has no executable bin/sfdk: $AURORA_SDK" >&2
      return 1
    }
    printf '%s\n' "$AURORA_SDK/bin/sfdk"
  elif command -v sfdk >/dev/null 2>&1; then
    command -v sfdk
  elif [[ -x "${HOME}/AuroraOS/bin/sfdk" ]]; then
    printf '%s\n' "${HOME}/AuroraOS/bin/sfdk"
  else
    echo 'Aurora SDK not found: set AURORA_SDK or SFDK.' >&2
    return 1
  fi
}

aurora_sdk_root() {
  if [[ -n "${AURORA_SDK:-}" ]]; then
    printf '%s\n' "$AURORA_SDK"
  else
    local sfdk
    sfdk=$(aurora_sfdk)
    cd -- "$(dirname -- "$sfdk")/.." && pwd -P
  fi
}

aurora_target() {
  if [[ -n "${AURORA_TARGET:-}" ]]; then
    printf '%s\n' "${AURORA_TARGET%.default}"
    return
  fi
  local sdk matches=() target
  sdk=$(aurora_sdk_root)
  shopt -s nullglob
  matches=("$sdk"/mersdk/targets/AuroraOS-*-armv7hl.default)
  shopt -u nullglob
  if [[ ${#matches[@]} -ne 1 ]]; then
    echo 'Set AURORA_TARGET to the installed ARMv7hl target name.' >&2
    return 1
  fi
  target=$(basename -- "${matches[0]}")
  printf '%s\n' "${target%.default}"
}

aurora_flutter() {
  if [[ -n "${FLUTTER_AURORA:-}" ]]; then
    [[ -x "$FLUTTER_AURORA" ]] || {
      echo "FLUTTER_AURORA is not executable: $FLUTTER_AURORA" >&2
      return 1
    }
    printf '%s\n' "$FLUTTER_AURORA"
  elif command -v flutter-aurora >/dev/null 2>&1; then
    command -v flutter-aurora
  elif [[ -x "$HOME/.local/opt/flutter_aurora/flutter_aurora_linux/bin/flutter" ]]; then
    printf '%s\n' "$HOME/.local/opt/flutter_aurora/flutter_aurora_linux/bin/flutter"
  elif [[ -x "$HOME/.local/opt/flutter_aurora_linux/bin/flutter" ]]; then
    printf '%s\n' "$HOME/.local/opt/flutter_aurora_linux/bin/flutter"
  else
    echo 'Flutter-Aurora not found: set FLUTTER_AURORA.' >&2
    return 1
  fi
}
