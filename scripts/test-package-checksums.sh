#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd -- "$script_dir/.." && pwd)
mkdir -p "${repo_root}/build"
tmp_root=$(mktemp -d "${repo_root}/build/package-checksums.XXXXXX")
trap 'rm -rf -- "$tmp_root"' EXIT

fail() {
  printf 'test-package-checksums.sh: %s\n' "$*" >&2
  exit 1
}

mkdir -p "$tmp_root/dist"
: > "$tmp_root/dist/libpid0-0.4.2.tar.gz"
: > "$tmp_root/dist/libpid0-0.4.2-x86_64-linux-gnu.tar.gz"
: > "$tmp_root/dist/libpid0-0.4.2.h.gz"

cmake -DPID0_ROOT="$tmp_root" -DPID0_VERSION=0.4.2 \
  -P "$repo_root/cmake/package_checksums.cmake"

manifest="$tmp_root/dist/libpid0-0.4.2-CHECKSUMS"
[[ -f "$manifest" ]] || fail "checksum manifest was not generated"
for artifact in libpid0-0.4.2.tar.gz libpid0-0.4.2-x86_64-linux-gnu.tar.gz libpid0-0.4.2.h.gz; do
  awk '{ print $2 }' "$manifest" | grep -Fx "$artifact" >/dev/null ||
    fail "checksum manifest omitted $artifact"
done

# A checksum-selected source fixture needs no target compiler or SDK build.
fixture="$tmp_root/inventory"
mkdir -p "$fixture/dist" "$fixture/stage/libpid0-0.4.2"
printf '0.4.2\n' > "$fixture/stage/libpid0-0.4.2/VERSION"
printf 'RELEASE_MANIFEST\nVERSION\n' > "$fixture/stage/libpid0-0.4.2/RELEASE_MANIFEST"
tar -C "$fixture/stage" -czf "$fixture/dist/libpid0-0.4.2.tar.gz" libpid0-0.4.2
(cd "$fixture/dist"; sha256sum libpid0-0.4.2.tar.gz > libpid0-0.4.2-CHECKSUMS)
verify() { PID0_DIST_DIR="$fixture/dist" "$repo_root/scripts/package-verify.sh"; }
reject() {
  if verify > "$fixture/rejection.log" 2>&1; then fail "accepted $1"; fi
  grep -F "$2" "$fixture/rejection.log" >/dev/null || { cat "$fixture/rejection.log" >&2; fail "incorrect diagnostic for $1"; }
}
verify
mv "$fixture/dist/libpid0-0.4.2-CHECKSUMS" "$fixture/dist/libpid0-0.4.3-CHECKSUMS"
reject 'manifest version mismatch' 'version'
mv "$fixture/dist/libpid0-0.4.3-CHECKSUMS" "$fixture/dist/libpid0-0.4.2-CHECKSUMS"
: > "$fixture/dist/libpid0-0.4.20.h.gz"
reject 'unlisted version sharing a prefix' 'version'
rm "$fixture/dist/libpid0-0.4.20.h.gz"
: > "$fixture/dist/libpid0-0.4.2.h"
reject 'obsolete uncompressed header' 'artifact'
rm "$fixture/dist/libpid0-0.4.2.h"
cat "$fixture/dist/libpid0-0.4.2-CHECKSUMS" > "$fixture/entry"
cat "$fixture/entry" >> "$fixture/dist/libpid0-0.4.2-CHECKSUMS"
reject 'duplicate upload entry' 'duplicate'
cp "$fixture/entry" "$fixture/dist/libpid0-0.4.2-CHECKSUMS"
verify
printf '0.4. 2\n' > "$fixture/stage/libpid0-0.4.2/VERSION"
tar -C "$fixture/stage" -czf "$fixture/dist/libpid0-0.4.2.tar.gz" libpid0-0.4.2
(cd "$fixture/dist"; sha256sum libpid0-0.4.2.tar.gz > libpid0-0.4.2-CHECKSUMS)
reject 'malformed source version' 'VERSION'

printf 'test-package-checksums.sh: checksum manifest contract ok\n'
