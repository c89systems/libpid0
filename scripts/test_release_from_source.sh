#!/usr/bin/env bash
set -euo pipefail

# Called by package-verify.sh with its verified, freshly extracted source payload.
source_root=${1:?verified source tree is required}
version=${2:?expected version is required}
cd "${source_root}"

./scripts/configure.sh release

if ! grep -Fxq "CMAKE_PROJECT_VERSION:STATIC=${version}" build/release/CMakeCache.txt; then
  printf 'test_release_from_source.sh: configured version does not match archive version %s\n' "${version}" >&2
  exit 1
fi

./scripts/build.sh release
./scripts/test.sh release

printf 'test_release_from_source.sh: source archive smoke ok\n'
