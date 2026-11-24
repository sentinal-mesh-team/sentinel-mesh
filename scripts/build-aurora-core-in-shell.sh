#!/bin/sh
# One process in the SDK build engine. sb2 selects the ARMv7hl compiler.
set -eu
root=$1
goroot=$2
output=$3
mode=$4
target=$5

export GOROOT="$goroot"
export PATH="$GOROOT/bin:$PATH"
export GOCACHE="$root/.build/sentinel/aurora/cache/go"
export GOMODCACHE="$root/.build/sentinel/aurora/cache/mod"
export TMPDIR="$root/.build/sentinel/aurora/tmp"
export GOPROXY=off
export CGO_ENABLED=1
export GOOS=linux
export GOARCH=arm
export GOARM=7
# Go is statically linked, so Scratchbox2 cannot intercept its child exec.
# Explicit sb2 keeps Go and GCC in the same engine filesystem and target ABI.
export CC="sb2 -t ${target}.default -m sdk-build gcc"

mkdir -p "$GOCACHE" "$TMPDIR" "$output"
cd "$root/core"
printf 'Go inside Aurora target: '
go version
printf 'C compiler: '
sb2 -t "${target}.default" -m sdk-build gcc -dumpmachine
if [ "$mode" = release ]; then
  go build -trimpath -buildvcs=false -buildmode=c-shared \
    -ldflags='-s -w' -o "$output/libsentinel_core.so" ./bridge
else
  go build -trimpath -buildvcs=false -buildmode=c-shared \
    -o "$output/libsentinel_core.so" ./bridge
fi
echo 'Go c-shared build completed inside SDK engine.'
