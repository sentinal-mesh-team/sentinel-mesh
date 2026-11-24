#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/aurora-env.sh"

root=$(aurora_root)
mode=${BUILD_MODE:-release}
[[ "$mode" == release || "$mode" == debug ]] || {
  echo 'BUILD_MODE must be release or debug.' >&2
  exit 2
}
action=${1:-}
[[ "$action" == quick || "$action" == built ]] || {
  echo 'Usage: run-aurora.sh {quick|built}' >&2
  exit 2
}

if [[ "$action" == quick ]]; then
  if bash "$root/scripts/aurora-build-state.sh" check; then
    echo 'Reusing the verified RPM; no rebuild needed.'
  else
    status=$?
    [[ "$status" -eq 1 ]] || exit "$status"
    if [[ ${AURORA_LAUNCH_DRY_RUN:-0} == 1 ]]; then
      echo 'Dry run: task build:aurora would run.'
      exit 0
    fi
    (cd "$root" && task build:aurora)
  fi
fi

artifact_dir="$root/.build/sentinel/aurora/artifacts"
shopt -s nullglob
rpms=("$artifact_dir"/*.armv7hl.rpm)
shopt -u nullglob
[[ ${#rpms[@]} -eq 1 ]] || {
  echo 'Expected exactly one built ARMv7hl RPM. Run task build:aurora first.' >&2
  exit 1
}
rpm=${rpms[0]}
recorded_mode=$(cat "$root/.build/sentinel/aurora/state/artifact-mode" 2>/dev/null || true)
[[ -z "$recorded_mode" || "$recorded_mode" == "$mode" ]] || {
  echo "The existing RPM is $recorded_mode; requested mode is $mode." >&2
  exit 1
}

flutter=$(aurora_flutter)
adt="$(dirname -- "$(readlink -f -- "$flutter")")/cache/artifacts/adt_tool/bin/adt"
[[ -x "$adt" ]] || { echo "Aurora Device Tool not found: $adt" >&2; exit 1; }
device=${AURORA_DEVICE:-}
if [[ -z "$device" ]]; then
  mapfile -t defaults < <("$adt" device list | awk \
    '/^#[0-9]+ / && / \(default\)$/ {sub(/^#[0-9]+ /, ""); sub(/ \(default\)$/, ""); print}')
  [[ ${#defaults[@]} -eq 1 ]] || {
    echo 'Set AURORA_DEVICE to an ID from flutter-aurora devices.' >&2
    "$adt" device list >&2
    exit 1
  }
  device=${defaults[0]}
fi

echo "RPM: $rpm"
echo "Device: $device"
if [[ ${AURORA_LAUNCH_DRY_RUN:-0} == 1 ]]; then
  echo 'Dry run: the RPM would be installed if needed, then the app would start.'
  exit 0
fi

rpm_hash=$(sha256sum "$rpm" | cut -d' ' -f1)
device_hash=$(printf '%s' "$device" | sha256sum | cut -d' ' -f1)
deployed_dir="$root/.build/sentinel/aurora/deployed"
deployed_file="$deployed_dir/$device_hash-$mode.sha256"
if [[ -f "$deployed_file" && $(cat "$deployed_file") == "$rpm_hash" ]] && \
  "$adt" device exec --device "$device" -- rpm -q ru.sentinelmesh.mobile \
    >/dev/null 2>&1; then
  echo 'This RPM is already installed on the device.'
else
  echo 'Installing RPM and preserving application data...'
  "$adt" device deploy --device "$device" --keep-user-data "$rpm"
  mkdir -p "$deployed_dir"
  printf '%s\n' "$rpm_hash" > "$deployed_file"
fi

echo 'Starting Sentinel Mesh...'
"$adt" app --device "$device" start ru.sentinelmesh.mobile
