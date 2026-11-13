#!/usr/bin/env bash
set -euo pipefail
script_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd -P -- "$script_dir/.." && pwd)
description=$("$script_dir/cpkt-aflpp.sh" discover)
afl_fuzz=$(sed -n 's/^afl_fuzz=//p' <<<"$description")
[[ -x "$afl_fuzz" ]] || { printf 'fuzz-smoke.sh: missing afl-fuzz\n' >&2; exit 1; }
case "${1:-smoke}" in
  smoke)
    binary="$repo_root/build/fuzz/fuzz/pid0-stop-timeout-fuzz"
    seeds="$repo_root/fuzz/seeds"
    output="$repo_root/build/fuzz/afl-out"
    seconds=5 ;;
  crash-check)
    binary="$repo_root/build/fuzz/fuzz/pid0-afl-crash-probe"
    seeds="$repo_root/build/fuzz/crash-seeds"
    output="$repo_root/build/fuzz/afl-crash-check"
    seconds=2
    mkdir -p "$seeds"
    printf '0' > "$seeds/valid" ;;
  *) printf 'usage: fuzz-smoke.sh [smoke|crash-check]\n' >&2; exit 2 ;;
esac
rm -rf -- "$output"
# Both targets disable dumpability before deferred forkserver initialization.
# The mandatory crash-check fixture proves actual SIGSEGV classification before
# parser fuzzing; the host's generic core_pattern preflight does not apply here.
AFL_NO_AFFINITY=1 AFL_I_DONT_CARE_ABOUT_MISSING_CRASHES=1 "$afl_fuzz" \
  -V "$seconds" -i "$seeds" -o "$output" -- "$binary"
crash=$(find "$output" -path '*/crashes/id:*' -print -quit)
hang=$(find "$output" -path '*/hangs/id:*' -print -quit)
if [[ "${1:-smoke}" == crash-check ]]; then
  segfault=$(find "$output" -path '*/crashes/id:*,sig:11,*' -print -quit)
  [[ -n "$segfault" && -z "$hang" ]] || { printf 'fuzz-smoke.sh: real crash detection failed\n' >&2; exit 1; }
  printf 'AFL++ detected the intentional SIGSEGV without saved hangs\n'
elif [[ -n "$crash" || -n "$hang" ]]; then
  printf 'fuzz-smoke.sh: saved crash or hang under build/fuzz/afl-out\n' >&2
  exit 1
fi
