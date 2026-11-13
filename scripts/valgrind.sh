#!/usr/bin/env bash
set -euo pipefail
script_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
command -v valgrind >/dev/null || { printf 'valgrind.sh: install Valgrind on the native x86_64 Linux host\n' >&2; exit 1; }
cd "$script_dir/.."
ctest --test-dir build/debug -L memory --stop-on-failure --output-on-failure --no-tests=error --parallel 1
