#!/usr/bin/env bash
set -euo pipefail
script_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
cd "${script_dir}/.."
command -v clang-format >/dev/null || { printf 'format.sh: clang-format is required\n' >&2; exit 1; }
mapfile -t sources < <(find include src example tests fuzz -type f \( -name '*.c' -o -name '*.h' \) | LC_ALL=C sort)
case "${1:-format-check}" in
  format) clang-format -i "${sources[@]}" ;;
  format-check) clang-format --dry-run --Werror "${sources[@]}" ;;
  *) exit 2 ;;
esac
