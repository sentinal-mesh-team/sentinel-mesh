#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
generated="$root/.build/sentinel"
if [[ -f "$generated/aurora/staged-native-library" ]]; then
  rm -f -- "$root/mobile/aurora/native/libsentinel_core.so"
fi
rm -rf -- "$generated"
echo 'Removed only .build/sentinel and its staged Aurora library.'
