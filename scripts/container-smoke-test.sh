#!/usr/bin/env bash
set -euo pipefail
script_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
root=$(cd -P -- "$script_dir/.." && pwd)
source "$script_dir/lib/container-runtime.sh"
pid0_prepare_podman "$root"
image="localhost/libpid0-example:smoke-$$"
trap '"${PID0_PODMAN[@]}" image rm "$image" >/dev/null 2>&1 || :' EXIT
PID0_CONTAINER_IMAGE="$image" "$script_dir/container-build.sh"
default_output=$("${PID0_PODMAN[@]}" run --rm --network=none "$image")
[[ "$default_output" == *'Hello World!'* ]] || { printf 'Unexpected default output: %s\n' "$default_output" >&2; exit 1; }
interactive_output=$(printf 'Alice\n' | "${PID0_PODMAN[@]}" run --rm --network=none -i "$image" -i)
[[ "$interactive_output" == *'Hello Alice!'* ]] || { printf 'Unexpected interactive output: %s\n' "$interactive_output" >&2; exit 1; }
printf 'Rootless Podman scratch example passed\n'
