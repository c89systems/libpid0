#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
mkdir -p "$root/build"
tmp=$(mktemp -d "$root/build/test-discover-target-tools.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/build"
for tool in gcc readelf nm; do
  printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/aarch64-linux-$tool"
  chmod +x "$tmp/bin/aarch64-linux-$tool"
done
: > "$tmp/loader"
cat > "$tmp/build/CMakeCache.txt" <<CACHE
PID0_TARGET_ID:STRING=aarch64-linux-gnu
CMAKE_C_COMPILER:FILEPATH=$tmp/bin/aarch64-linux-gcc
CMAKE_READELF:FILEPATH=$tmp/bin/aarch64-linux-readelf
CMAKE_NM:FILEPATH=$tmp/bin/aarch64-linux-nm
PID0_BOOTLIN_ELF_INTERPRETER:FILEPATH=$tmp/loader
PID0_BOOTLIN_RUNTIME_RPATH:STRING=$tmp/runtime
CACHE
"$root/scripts/discover_target_tools.sh" --build-dir "$tmp/build" --target-id aarch64-linux-gnu | grep -Fx "READELF=$tmp/bin/aarch64-linux-readelf"
for args in '--target-id aarch64-linux-gnu' '--build-dir missing --target-id aarch64-linux-gnu' "--build-dir $tmp/build --target-id x86_64-linux-gnu"; do
  # Fixture paths contain no whitespace here.
  if "$root/scripts/discover_target_tools.sh" $args > "$tmp/log" 2>&1; then exit 1; fi
done
rm "$tmp/bin/aarch64-linux-readelf"
if "$root/scripts/discover_target_tools.sh" --build-dir "$tmp/build" --target-id aarch64-linux-gnu > "$tmp/log" 2>&1; then
  printf 'missing target tool was accepted\n' >&2; exit 1
fi
