#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/aurora-env.sh"

root=$(aurora_root)
mode=${BUILD_MODE:-release}
[[ "$mode" == release || "$mode" == debug ]] || {
  echo 'BUILD_MODE must be release or debug.' >&2
  exit 2
}
state_dir="$root/.build/sentinel/aurora/state"
state_file="$state_dir/$mode.txt"
artifact_dir="$root/.build/sentinel/aurora/artifacts"

artifact() {
  local rpms=()
  shopt -s nullglob
  rpms=("$artifact_dir"/*.armv7hl.rpm)
  shopt -u nullglob
  [[ ${#rpms[@]} -eq 1 ]] || return 1
  printf '%s\n' "${rpms[0]}"
}

fingerprint() {
  local target flutter sfdk path
  target=$(aurora_target)
  flutter=$(aurora_flutter)
  sfdk=$(aurora_sfdk)
  (
    cd "$root"
    printf 'mode=%s\ntarget=%s\nsdk=%s\ngo=%s\ngoroot=%s\ngoflags=%s\ncgo_cflags=%s\ncgo_ldflags=%s\nflutter=%s\n' \
      "$mode" "$target" "$(readlink -f -- "$(aurora_sdk_root)")" \
      "$(go version)" "$(go env GOROOT)" "${GOFLAGS:-}" \
      "${CGO_CFLAGS:-}" "${CGO_LDFLAGS:-}" "$(readlink -f -- "$flutter")"
    "$flutter" --version
    "$sfdk" --version
    sha256sum -- Taskfile.yml mobile/pubspec.yaml mobile/aurora_pubspec.lock \
      mobile/tool/aurora.sh
    while IFS= read -r -d '' path; do
      case "$path" in
        core/*_test.go|core/Taskfile.yml|mobile/aurora/*.md|\
        mobile/aurora/native/libsentinel_core.so|\
        mobile/aurora/flutter/ephemeral/*|\
        scripts/aurora-build-state.sh|scripts/run-aurora.sh|\
        scripts/clean-generated.sh|scripts/aurora-doctor.sh|\
        scripts/check-go.sh|scripts/test-host-ffi.sh|scripts/aurora-gcc)
          continue ;;
      esac
      sha256sum -- "$path"
    done < <(rg --files -0 core mobile/lib mobile/assets mobile/aurora scripts | sort -z)
  ) | sha256sum | cut -d' ' -f1
}

case "${1:-}" in
  record)
    rpm=$(artifact) || { echo 'Expected exactly one built ARMv7hl RPM.' >&2; exit 1; }
    mkdir -p "$state_dir"
    temp=$(mktemp "$state_dir/.record.XXXXXX")
    {
      fingerprint
      sha256sum "$rpm" | cut -d' ' -f1
    } > "$temp"
    mv -- "$temp" "$state_file"
    printf '%s\n' "$mode" > "$state_dir/artifact-mode"
    echo "Build state recorded for $mode."
    ;;
  check)
    rpm=$(artifact) || { echo 'Aurora RPM is missing or ambiguous.'; exit 1; }
    [[ -s "$state_file" ]] || { echo 'No successful full-build record.'; exit 1; }
    [[ $(cat "$state_dir/artifact-mode" 2>/dev/null || true) == "$mode" ]] || {
      echo 'Existing RPM belongs to another build mode.'
      exit 1
    }
    mapfile -t stored < "$state_file"
    [[ ${#stored[@]} -eq 2 ]] || { echo 'Build record is incomplete.'; exit 1; }
    current=$(fingerprint)
    [[ "${stored[0]}" == "$current" ]] || { echo 'Source or toolchain changed.'; exit 1; }
    rpm_hash=$(sha256sum "$rpm" | cut -d' ' -f1)
    [[ "${stored[1]}" == "$rpm_hash" ]] || { echo 'Built RPM changed.'; exit 1; }
    echo "Aurora RPM is current ($mode)."
    ;;
  *)
    echo 'Usage: aurora-build-state.sh {record|check}' >&2
    exit 2
    ;;
esac
