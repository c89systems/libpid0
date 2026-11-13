#!/usr/bin/env bash
set -euo pipefail
script_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
cd "${script_dir}/.."
ctest --preset "${1:-debug}" -L local --stop-on-failure --no-tests=error --parallel 1
