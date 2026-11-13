#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd -- "${script_dir}/.." && pwd)"
dist_dir="${repo_root}/dist"
tmp_root=""

cleanup() {
  local result=$?
  if ((result != 0)); then
    printf 'test_release_from_source.sh: failed reconstruction preserved at %s\n' "${tmp_root}" >&2
    return
  fi
  if [[ -n "${tmp_root}" ]]; then
    rm -rf -- "${tmp_root}"
  fi
}
trap cleanup EXIT

version="$("${script_dir}/release_version.sh")"
checksum_file="${dist_dir}/libpid0-${version}-CHECKSUMS"
if [[ ! -f "${checksum_file}" ]]; then
  printf 'test_release_from_source.sh: no checksum manifest found in %s\n' "${dist_dir}" >&2
  exit 1
fi
(
  cd "${dist_dir}"
  sha256sum -c "$(basename -- "${checksum_file}")" >/dev/null
)

source_artifact="$(awk '{ print $2 }' "${checksum_file}" | grep -E '^libpid0-[0-9]+\.[0-9]+\.[0-9]+\.tar\.gz$' || true)"
if [[ -z "${source_artifact}" ]]; then
  printf 'test_release_from_source.sh: checksum manifest does not list source archive\n' >&2
  exit 1
fi

version="${source_artifact#libpid0-}"
version="${version%.tar.gz}"
mkdir -p "${repo_root}/build"
tmp_root="$(mktemp -d "${repo_root}/build/source-smoke.XXXXXX")"
tar -xzf "${dist_dir}/${source_artifact}" -C "${tmp_root}"
source_root="${tmp_root}/libpid0-${version}"

(
  cd "${source_root}"
  find . -mindepth 1 \( -type f -o -type l \) -printf '%P\n' | LC_ALL=C sort
) > "${tmp_root}/source-archive-files"
cmp -s "${source_root}/RELEASE_MANIFEST" "${tmp_root}/source-archive-files" || {
  printf 'test_release_from_source.sh: source archive payload does not exactly match RELEASE_MANIFEST\n' >&2
  exit 1
}

(
  cd "${source_root}"
  env -u PID0_VERSION_OVERRIDE ./scripts/configure.sh release >/dev/null
  cmake --build --preset release --parallel "${CMAKE_BUILD_PARALLEL_LEVEL:-2}" >/dev/null
)

configured_version="$(awk -F= '$1 ~ "^CMAKE_PROJECT_VERSION:" { print $2; exit }' "${source_root}/build/release/CMakeCache.txt")"
if [[ "${configured_version}" != "${version}" ]]; then
  printf 'test_release_from_source.sh: configured version %s != archive version %s\n' "${configured_version}" "${version}" >&2
  exit 1
fi

(cd "${source_root}"; ./scripts/test.sh release)

printf 'test_release_from_source.sh: source archive smoke ok\n'
