#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd -P -- "$script_dir/.." && pwd)
build_dir="${1:-${repo_root}/build/debug}"
shift || true

exec "${build_dir}/example/pid0-example" "$@"
