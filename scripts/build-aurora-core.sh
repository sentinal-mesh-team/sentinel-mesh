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
command -v go >/dev/null || { echo 'Go is required.' >&2; exit 1; }

# The installed x86_64 Go toolchain is static and can run in the SDK engine.
# Copy into the shared workspace instead of installing anything in the SDK.
goroot=$(go env GOROOT)
[[ "$(go env GOHOSTOS)/$(go env GOHOSTARCH)" == linux/amd64 ]] || {
  echo 'Aurora build engine requires a Linux x86_64 Go toolchain.' >&2
  exit 1
}
file "$goroot/bin/go" | grep -q 'statically linked' || {
  echo 'Use a statically linked Linux x86_64 Go toolchain (official Go tarball).' >&2
  exit 1
}
version=$(go env GOVERSION | sed 's/[^A-Za-z0-9._-]/_/g')
staged_go="$root/.build/sentinel/aurora/toolchains/$version"
if [[ ! -f "$staged_go/.ready" ]]; then
  echo "Preparing SDK-visible Go toolchain: $staged_go"
  mkdir -p "$staged_go"
  cp -R -- "$goroot/." "$staged_go/"
  touch "$staged_go/.ready"
fi

cache="$root/.build/sentinel/aurora/cache"
mkdir -p "$cache/mod" "$cache/go" "$root/.build/sentinel/aurora/tmp"
echo 'Downloading Go modules into the shared build cache...'
(cd "$root/core" && GOMODCACHE="$cache/mod" go mod download)

output="$root/.build/sentinel/aurora/armv7hl/$mode"
mkdir -p "$output"
echo "Building for $target ($mode) inside one Aurora build engine..."
log="$root/.build/sentinel/aurora/core-$mode.log"
if (cd "$root/mobile" && "$sfdk" engine exec /bin/sh \
  "$root/scripts/build-aurora-core-in-shell.sh" \
  "$root" "$staged_go" "$output" "$mode" "$target") >"$log" 2>&1; then
  cat "$log"
else
  status=$?
  cat "$log" >&2
  exit "$status"
fi

bash "$root/scripts/verify-aurora-core.sh" "$output/libsentinel_core.so"
mkdir -p "$root/mobile/aurora/native"
cp -- "$output/libsentinel_core.so" "$root/mobile/aurora/native/libsentinel_core.so"
touch "$root/.build/sentinel/aurora/staged-native-library"
printf '%s\n' "$mode" > "$root/.build/sentinel/aurora/staged-mode"
echo "Staged: $root/mobile/aurora/native/libsentinel_core.so"
