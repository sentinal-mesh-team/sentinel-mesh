#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/aurora-env.sh"
root=$(aurora_root)
flutter=$(aurora_flutter)
target=$(aurora_target)
target_version=${target#AuroraOS-}
target_version=${target_version%-armv7hl}
target_series=$(printf '%s\n' "$target_version" | cut -d. -f1-3)
mode=${BUILD_MODE:-release}
[[ "$mode" == release || "$mode" == debug ]] || {
  echo 'BUILD_MODE must be release or debug.' >&2
  exit 2
}
library="$root/mobile/aurora/native/libsentinel_core.so"
staged_mode=$(cat "$root/.build/sentinel/aurora/staged-mode" 2>/dev/null || true)
[[ "$staged_mode" == "$mode" ]] || {
  echo "Staged Go library mode is '$staged_mode', requested RPM mode is '$mode'." >&2
  echo 'Run task core:build:aurora with the same BUILD_MODE first.' >&2
  exit 1
}
bash "$root/scripts/verify-aurora-core.sh" "$library"

echo "Building Flutter-Aurora RPM for aurora-arm ($mode)..."
FLUTTER_AURORA="$flutter" bash "$root/mobile/tool/aurora.sh" build \
  "--$mode" --target-platform aurora-arm \
  --dart-define=SENTINEL_NATIVE_CORE=true

shopt -s nullglob
rpms=("$root"/mobile/build/aurora/bt_"$target_series"/aurora-arm/"$mode"/RPMS/*.armv7hl.rpm)
shopt -u nullglob
if [[ ${#rpms[@]} -ne 1 ]]; then
  echo "Expected one ARMv7hl RPM built with Aurora SDK $target_series; found ${#rpms[@]}." >&2
  exit 1
fi
rpm=${rpms[0]}
contents=$(rpm2cpio "$rpm" | cpio -t 2>/dev/null)
printf '%s\n' "$contents" | grep -x './usr/share/ru.sentinelmesh.mobile/lib/libsentinel_core.so' >/dev/null || {
  echo "RPM does not contain libsentinel_core.so at the Dart FFI path: $rpm" >&2
  exit 1
}
check_dir="$root/.build/sentinel/aurora/package-check"
mkdir -p "$check_dir"
(cd "$check_dir" && rpm2cpio "$rpm" | cpio -idu --quiet \
  './usr/share/ru.sentinelmesh.mobile/lib/libsentinel_core.so')
bash "$root/scripts/verify-aurora-core.sh" \
  "$check_dir/usr/share/ru.sentinelmesh.mobile/lib/libsentinel_core.so"
artifact_dir="$root/.build/sentinel/aurora/artifacts"
mkdir -p "$artifact_dir"
archive_dir="$artifact_dir/archive"
mkdir -p "$archive_dir"
shopt -s nullglob
for previous_rpm in "$artifact_dir"/*.armv7hl.rpm; do
  previous_hash=$(sha256sum "$previous_rpm" | cut -d' ' -f1)
  mv -- "$previous_rpm" "$archive_dir/$previous_hash-$(basename -- "$previous_rpm")"
done
shopt -u nullglob
cp -- "$rpm" "$artifact_dir/"
file "$artifact_dir/$(basename -- "$rpm")"
echo "Verified RPM: $artifact_dir/$(basename -- "$rpm")"
