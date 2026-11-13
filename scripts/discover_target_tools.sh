#!/usr/bin/env bash
set -euo pipefail
die() { printf 'discover_target_tools: %s\n' "$*" >&2; exit 1; }
build_dir= target_id=
while (($#)); do
  case "$1" in
    --build-dir|--target-id)
      (($# >= 2)) || die "missing value for $1"
      if [[ "$1" == --build-dir ]]; then build_dir=$2; else target_id=$2; fi
      shift 2 ;;
    *) die "usage: $0 --build-dir <dir> --target-id <id>" ;;
  esac
done
[[ -n "$target_id" && -n "$build_dir" ]] || die 'build directory and target id are required; configure the selected target first'
cache="$build_dir/CMakeCache.txt"
[[ -f "$cache" ]] || die "configure the selected target first: missing $cache"
value() { sed -n "s/^$1:[^=]*=//p" "$cache"; }
[[ "$(value PID0_TARGET_ID)" == "$target_id" ]] || die "configured target does not match $target_id"
cc=$(value CMAKE_C_COMPILER)
readelf=$(value CMAKE_READELF)
nm=$(value CMAKE_NM)
interpreter=$(value PID0_BOOTLIN_ELF_INTERPRETER)
runtime_rpath=$(value PID0_BOOTLIN_RUNTIME_RPATH)
[[ -x "$cc" && -x "$readelf" && -x "$nm" && -f "$interpreter" && -n "$runtime_rpath" ]] ||
  die "selected target tools or runtime unavailable; reprepare $target_id"
printf 'TARGET_ID=%s\nCC=%s\nREADELF=%s\nNM=%s\nINTERPRETER=%s\nRUNTIME_RPATH=%s\n' \
  "$target_id" "$cc" "$readelf" "$nm" "$interpreter" "$runtime_rpath"
