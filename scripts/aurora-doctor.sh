#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/aurora-env.sh"
root=$(aurora_root)
for tool in task go file readelf rpm2cpio cpio rg sha256sum awk; do
  command -v "$tool" >/dev/null || {
    echo "Required tool missing: $tool" >&2
    exit 1
  }
done
sfdk=$(aurora_sfdk)
target=$(aurora_target)
flutter=$(aurora_flutter)
echo "Project: $root"
echo "Task: $(task --version)"
echo "Go: $(go version)"
[[ "$(go env GOHOSTOS)/$(go env GOHOSTARCH)" == linux/amd64 ]] || {
  echo 'Go host toolchain must be linux/amd64 for this Aurora SDK build engine.' >&2
  exit 1
}
file "$(go env GOROOT)/bin/go" | grep -q 'statically linked' || {
  echo 'Use a statically linked Linux x86_64 Go toolchain.' >&2
  exit 1
}
echo "Aurora SDK: $(aurora_sdk_root)"
echo "Aurora target: $target"
echo "Flutter-Aurora: $flutter"
"$flutter" --version | head -3
compiler=$(cd "$root/mobile" && "$sfdk" -c "target=$target" build-shell gcc -dumpmachine)
[[ "$compiler" == armv7hl-meego-linux-gnueabi ]] || {
  echo "Unexpected target compiler: $compiler" >&2
  exit 1
}
echo "Target compiler: $compiler"
echo 'Doctor checks passed. Device OS compatibility needs a device test.'
