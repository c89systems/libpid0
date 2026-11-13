#!/usr/bin/env bash
set -euo pipefail
script_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
cd "${script_dir}/.."
for output in build dist .cache; do
  [[ ! -L "$output" ]] || { printf 'configure.sh: %s/ must belong to this checkout, not a symlink\n' "$output" >&2; exit 1; }
done
preset=${1:-debug}
(($# == 0)) || shift
case "$preset" in
  debug|release|asan|fuzz) target=x86_64-linux-gnu ;;
  static-release) target=x86_64-linux-musl ;;
  x86_64-linux-gnu-release|x86_64-linux-musl-release|aarch64-linux-gnu-release|aarch64-linux-musl-release|armhf-linux-gnu-release|armhf-linux-musl-release)
    target=${preset%-release} ;;
  *) printf 'configure.sh: unknown preset: %s\n' "$preset" >&2; exit 2 ;;
esac
"${script_dir}/cpkt-toolchains.sh" ensure "$target" >/dev/null
if [[ "$preset" == fuzz ]]; then
  "${script_dir}/cpkt-aflpp.sh" ensure
fi
cmake --preset "$preset" -DPID0_VERSION_OVERRIDE="${PID0_VERSION_OVERRIDE:-}" "$@"
