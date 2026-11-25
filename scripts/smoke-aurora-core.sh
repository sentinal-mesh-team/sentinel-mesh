#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/aurora-env.sh"
root=$(aurora_root)
sfdk=$(aurora_sfdk)
target=$(aurora_target)
mode=${BUILD_MODE:-release}
[[ "$mode" == release || "$mode" == debug ]] || {
  echo 'BUILD_MODE must be release or debug.' >&2
  exit 2
}
library="$root/.build/sentinel/aurora/armv7hl/$mode/libsentinel_core.so"
bash "$root/scripts/verify-aurora-core.sh" "$library"
output="$root/.build/sentinel/aurora/smoke/$mode"
(cd "$root/mobile" && "$sfdk" engine exec /bin/sh \
  "$root/scripts/smoke-aurora-core-in-engine.sh" \
  "$root" "$target" "$output" "$library")
echo "SDK-emulated SQLite smoke database: $output/smoke.*.db"
