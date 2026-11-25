#!/bin/sh
set -eu
root=$1
target=$2
output=$3
library=$4
mkdir -p "$output"
sb2 -t "${target}.default" -m sdk-build gcc -Wall -Wextra \
  -o "$output/aurora-ffi-smoke" "$root/scripts/aurora-ffi-smoke.c" -ldl
database=$(mktemp "$output/smoke.XXXXXX.db")
sb2 -t "${target}.default" "$output/aurora-ffi-smoke" \
  "$library" "$database"
test -s "$database"
