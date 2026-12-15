#!/usr/bin/env bash
set -euo pipefail
# readelf translates field names (for example, Class/Machine) in Russian locales.
# Keep the ABI checks deterministic without changing the caller's locale.
export LC_ALL=C
library=${1:?Usage: verify-aurora-core.sh PATH_TO_SO}
[[ -s "$library" ]] || { echo "Missing or empty library: $library" >&2; exit 1; }
for tool in file readelf; do
  command -v "$tool" >/dev/null || { echo "Missing tool: $tool" >&2; exit 1; }
done

header=$(readelf -h "$library")
[[ "$header" =~ Class:[[:space:]]*ELF32 ]] || { echo 'Expected ELF32.' >&2; exit 1; }
[[ "$header" =~ Machine:[[:space:]]*ARM ]] || { echo 'Expected ARM.' >&2; exit 1; }
attributes=$(readelf -A "$library")
[[ "$attributes" == *'Tag_ABI_VFP_args: VFP registers'* ]] || {
  echo 'Expected ARM hard-float ABI.' >&2
  exit 1
}
symbols=$(readelf -Ws "$library")
[[ "$symbols" =~ [[:space:]]Initialize$|[[:space:]]Initialize[[:space:]] ]] || {
  echo 'Missing Initialize export.' >&2
  exit 1
}
[[ "$symbols" =~ [[:space:]]Shutdown$|[[:space:]]Shutdown[[:space:]] ]] || {
  echo 'Missing Shutdown export.' >&2
  exit 1
}
for symbol in NetworkInitialize NetworkStart NetworkStop NetworkEmitEvent \
  NetworkPollCommand NetworkCommandResult NetworkNeighbors NetworkLastError NetworkFree \
  ChatSend ChatRetry ChatMessages ChatConversations; do
  [[ "$symbols" =~ [[:space:]]${symbol}$|[[:space:]]${symbol}[[:space:]] ]] || {
    echo "Missing ${symbol} export." >&2
    exit 1
  }
done
dynamic=$(readelf -d "$library")
[[ "$dynamic" == *NEEDED* ]] || { echo 'Missing dynamic dependencies.' >&2; exit 1; }

file "$library"
echo 'ELF32 ARM hard-float ABI and FFI symbols verified.'
printf '%s\n' "$dynamic" | grep -E 'NEEDED|RUNPATH|RPATH'
