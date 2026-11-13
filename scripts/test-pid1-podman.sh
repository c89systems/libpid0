#!/usr/bin/env bash
set -euo pipefail
root=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
helper=${1:?test helper is required}
collection=${2:?selected toolchain is required}
mode=${3:-plain}
[[ "$mode" == plain || "$mode" == valgrind ]] || exit 2
source "$root/scripts/lib/container-runtime.sh"
pid0_prepare_podman "$root"
work=$(mktemp -d "$root/build/pid1-podman.XXXXXXXX")
manifests=()
cleanup() {
  local result=$? manifest
  for manifest in "${manifests[@]}"; do
    "${PID0_PODMAN[@]}" kube down "$manifest" >> "$work/teardown.log" 2>&1 || result=1
  done
  if ((result != 0)); then
    printf 'PID1 Podman test failed; evidence: %s\n' "$work" >&2
    cat "$work/"*.log >&2 2>/dev/null || :
  else
    rm -rf -- "$work"
  fi
  exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
image=$("${PID0_PODMAN[@]}" build --quiet --layers --pull=never -f "$root/tests/Containerfile" "$root/tests")
binary_root=$(cd -- "$(dirname -- "$helper")/.." && pwd -P)
for case_name in exit signal timeout; do
  pod="pid0-${work##*/}-$case_name"
  pod=${pod,,}
  state="$work/$case_name"
  mkdir -p "$state/tmp"
  argument=24
  if [[ "$case_name" != exit ]]; then
    mkfifo "$state/ready"
    argument=/state/ready
  fi
  manifest="$work/$case_name.yaml"
  cmake "-DPID0_POD_NAME=$pod" "-DPID0_IMAGE=$image" "-DPID0_BINARY_ROOT=$binary_root" \
    "-DPID0_TOOLCHAIN_ROOT=$collection" "-DPID0_STATE=$state" "-DPID0_HELPER=$helper" \
    "-DPID0_CASE=$case_name" "-DPID0_ARGUMENT=$argument" "-DPID0_MODE=$mode" \
    "-DPID0_MANIFEST=$manifest" -P "$root/tests/pid0_podman_manifest.cmake"
  manifests+=("$manifest")
  "${PID0_PODMAN[@]}" kube play --network=none --log-driver=k8s-file "$manifest" > "$work/$case_name.log" 2>&1
  container="$pod-app"
  if [[ "$case_name" != exit ]]; then
    timeout 15 bash -c 'IFS= read -r message < "$1"; [[ "$message" == ready ]]' bash "$state/ready"
    "${PID0_PODMAN[@]}" kill --signal TERM "$container" >> "$work/$case_name.log"
  fi
  status=$(timeout 30 "${PID0_PODMAN[@]}" wait "$container")
  "${PID0_PODMAN[@]}" logs "$container" >> "$work/$case_name.log" 2>&1
  expected=24
  [[ "$case_name" != signal ]] || expected=143
  [[ "$case_name" != timeout ]] || expected=137
  [[ "$status" == "$expected" ]] || { printf '%s exited %s, expected %s\n' "$case_name" "$status" "$expected" >&2; exit 1; }
  if [[ "$mode" == valgrind ]]; then
    cat "$state/"valgrind.*.log
  fi
  "${PID0_PODMAN[@]}" kube down "$manifest" >> "$work/teardown.log" 2>&1
  unset 'manifests[-1]'
  printf 'PID1 Podman %s (%s): exit %s passed\n' "$case_name" "$mode" "$status"
done
