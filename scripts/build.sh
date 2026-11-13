#!/usr/bin/env bash
set -euo pipefail
script_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
cd "${script_dir}/.."
cmake --build --preset "${1:-debug}" --parallel "${CMAKE_BUILD_PARALLEL_LEVEL:-2}"
