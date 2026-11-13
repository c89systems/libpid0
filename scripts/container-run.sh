#!/usr/bin/env bash
set -euo pipefail
script_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
root=$(cd -P -- "$script_dir/.." && pwd)
"$script_dir/container-build.sh"
source "$script_dir/lib/container-runtime.sh"
pid0_prepare_podman "$root"
run_flags=(--rm --network=none)
[[ ! -t 0 ]] || run_flags+=(-i)
[[ ! -t 1 ]] || run_flags+=(-t)
exec "${PID0_PODMAN[@]}" run "${run_flags[@]}" "${PID0_CONTAINER_IMAGE:-localhost/libpid0-example:local}" "$@"
