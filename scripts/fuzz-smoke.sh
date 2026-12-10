#!/usr/bin/env bash
set -euo pipefail
(($# == 0)) || { printf 'usage: fuzz-smoke.sh\n' >&2; exit 2; }
script_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd -P -- "$script_dir/.." && pwd)
description=$("$script_dir/cpkt-aflpp.sh" discover)
afl_fuzz=$(sed -n 's/^afl_fuzz=//p' <<<"$description")
[[ -x "$afl_fuzz" ]] || { printf 'fuzz-smoke.sh: missing afl-fuzz\n' >&2; exit 1; }
binary="$repo_root/build/fuzz/fuzz/pid0-stop-timeout-fuzz"
seeds="$repo_root/fuzz/seeds"
output="$repo_root/build/fuzz/afl-out"
rm -rf -- "$output"
# The parser target disables core delivery before starting the forkserver
# and exits 111 if runtime setup or allocation fails.
AFL_NO_AFFINITY=1 AFL_I_DONT_CARE_ABOUT_MISSING_CRASHES=1 AFL_CRASH_EXITCODE=111 "$afl_fuzz" \
  -V 5 -i "$seeds" -o "$output" -- "$binary"
awk -F '[[:space:]]*:[[:space:]]*' '
  $1 == "execs_done" { executions = $2 }
  $1 == "saved_crashes" { crashes = $2 }
  $1 == "saved_hangs" { hangs = $2 }
  END {
    if (executions !~ /^[1-9][0-9]*$/ || crashes !~ /^[0-9]+$/ || hangs !~ /^[0-9]+$/) {
      print "fuzz-smoke.sh: missing or invalid AFL++ counters in " FILENAME > "/dev/stderr"
      exit 1
    }
    printf "AFL++ executions %s, saved crashes %s, saved hangs %s (%s)\n", executions, crashes, hangs, FILENAME
    exit (crashes != 0 || hangs != 0)
  }
' "$output/default/fuzzer_stats"
