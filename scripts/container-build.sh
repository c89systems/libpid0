#!/usr/bin/env bash
set -euo pipefail
script_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
root=$(cd -P -- "$script_dir/.." && pwd)
source "$script_dir/lib/container-runtime.sh"
pid0_prepare_podman "$root"
"$script_dir/configure.sh" static-release -DPID0_BUILD_TESTS=OFF
cmake --build "$root/build/static-release" --target pid0-example --parallel "${CMAKE_BUILD_PARALLEL_LEVEL:-2}"
context="$root/build/container-example"
mkdir -p "$context"
cp "$root/build/static-release/example/pid0-example" "$context/pid0-example"
exec "${PID0_PODMAN[@]}" build --pull=never -t "${PID0_CONTAINER_IMAGE:-localhost/libpid0-example:local}" -f "$root/example/Containerfile" "$context"
