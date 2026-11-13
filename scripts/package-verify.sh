#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd -- "${script_dir}/.." && pwd)"
dist_dir="${PID0_DIST_DIR:-${repo_root}/dist}"
tmp_root=""

cleanup() {
  if [[ -n "${tmp_root}" ]]; then
    rm -rf -- "${tmp_root}"
  fi
}
trap cleanup EXIT

fail() {
  printf 'package-verify.sh: %s\n' "$*" >&2
  exit 1
}

require_file() {
  [[ -f "$1" ]] || fail "missing file: $1"
}

require_symlink() {
  local archive_path="$1"
  local link_path="$2"
  local link_target="$3"

  tar -tvzf "${archive_path}" | awk -v link_path="${link_path}" -v link_target="${link_target}" '
    index($0, " " link_path " -> " link_target) > 0 { found = 1 }
    END { exit found ? 0 : 1 }
  ' || fail "${archive_path} does not contain symlink ${link_path} -> ${link_target}"
}

assert_root_owned() {
  local archive_path="$1"

  tar --numeric-owner -tvzf "${archive_path}" | awk '$2 != "0/0" { exit 1 }' ||
    fail "${archive_path} contains non-root owner/group metadata"
}

artifact_version() {
  local first_artifact="$1"

  if [[ "${first_artifact}" =~ ^libpid0-([0-9]+\.[0-9]+\.[0-9]+)(\.tar\.gz|\.h\.gz|-(x86_64|aarch64|armhf)-linux-(gnu|musl)\.tar\.gz)$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
    return
  fi
  fail "cannot derive version from artifact name: ${first_artifact}"
}

scan_forbidden_paths() {
  local scan_root="$1"
  local artifact_name="$2"
  local dependency_cache="${CPKT_DEPENDENCY_CACHE:-${XDG_CACHE_HOME:-${HOME}/.cache}/cpkt/deps}"
  local toolchain_cache="${CPKT_TOOLCHAIN_CACHE:-${XDG_CACHE_HOME:-${HOME}/.cache}/cpkt/toolchains}"
  local forbidden_path=""
  local escaped_path=""
  local -a forbidden_patterns=()
  local grep_output=""

  for forbidden_path in "${repo_root}" "${HOME}" "${dependency_cache}" "${toolchain_cache}"; do
    escaped_path="$(printf '%s\n' "${forbidden_path}" | sed 's/[.[\*^$()+?{}|]/\\&/g')"
    forbidden_patterns+=("${escaped_path}" "file://${escaped_path}")
  done

  grep_output="$(grep -R -a -n -E "$(IFS='|'; printf '%s' "${forbidden_patterns[*]}")" "${scan_root}" 2>/dev/null || true)"
  if [[ -n "${grep_output}" ]]; then
    printf '%s\n' "${grep_output}" | sed -n '1,10p' >&2
    fail "${artifact_name} contains local path material"
  fi
}

verify_elf_metadata() {
  local extract_root="$1"
  local artifact_name="$2"
  local readelf_bin="$3"
  local elf_path=""
  local metadata=""
  local program_headers=""
  local interpreter=""
  local magic=""

  [[ -x "${readelf_bin}" ]] || fail "target readelf is unavailable for ${artifact_name}: ${readelf_bin}"
  command -v od >/dev/null 2>&1 || fail 'od (coreutils) is required for ELF inspection'

  while IFS= read -r -d '' elf_path; do
    magic="$(od -An -N4 -tx1 -- "${elf_path}")" || fail "unable to inspect file: ${elf_path}"
    [[ "${magic//[[:space:]]/}" == 7f454c46 ]] || continue
    metadata="$("${readelf_bin}" -d "${elf_path}")"
    program_headers="$("${readelf_bin}" -l "${elf_path}")"
    interpreter="$(sed -n 's/.*Requesting program interpreter: \(.*\)\].*/\1/p' <<<"${program_headers}")"
    if [[ -n "${interpreter}" ]]; then
      case "${interpreter}" in
        /lib/*|/lib64/*|/usr/lib/*|/usr/lib64/*) ;;
        *) fail "${artifact_name} contains non-portable ELF interpreter in ${elf_path}: ${interpreter}" ;;
      esac
    fi
    if printf '%s\n' "${metadata}" | grep -Eq 'RPATH|RUNPATH'; then
      local paths entry
      local -a entries
      while IFS= read -r paths; do
        [[ -n "${paths}" && "${paths}" != :* && "${paths}" != *: && "${paths}" != *::* ]] ||
          fail "${artifact_name} contains non-relocatable ELF runtime path in ${elf_path}"
        IFS=: read -r -a entries <<<"${paths}"
        for entry in "${entries[@]}"; do
          case "${entry}" in
            '$ORIGIN'|'$ORIGIN/'*) ;;
            *) fail "${artifact_name} contains non-relocatable ELF runtime path in ${elf_path}" ;;
          esac
        done
      done < <(sed -n '/(RPATH)\|(RUNPATH)/s/.*\[\(.*\)\].*/\1/p' <<<"${metadata}")
      if printf '%s\n' "${metadata}" | grep -Eq "${repo_root}|${HOME}|/tmp|/var/tmp|/usr/local"; then
        fail "${artifact_name} contains local ELF runtime path in ${elf_path}"
      fi
    fi
  done < <(find "${extract_root}" -type f -print0)
}

verify_bootlin_runtime() {
  local executable="$1"
  local target_id="$2"
  local readelf_bin="$3"
  local expected_interpreter="$4"
  local expected_runtime_rpath="$5"
  local program_headers=""
  local dynamic_section=""
  local interpreter=""
  local rpath=""

  program_headers="$("${readelf_bin}" -l "${executable}")"
  dynamic_section="$("${readelf_bin}" -d "${executable}")"
  interpreter="$(sed -n 's/.*Requesting program interpreter: \(.*\)\].*/\1/p' <<<"${program_headers}")"
  rpath="$(sed -n 's/.*(RPATH).*\[\(.*\)\].*/\1/p' <<<"${dynamic_section}")"
  [[ "${interpreter}" == "${expected_interpreter}" ]] ||
    fail "SDK consumer for ${target_id} does not use the selected Bootlin ELF interpreter: ${executable}"
  [[ -n "${rpath}" && "${rpath}" == "${expected_runtime_rpath}"* ]] ||
    fail "SDK consumer for ${target_id} does not use the selected Bootlin runtime RPATH: ${executable}"
  if printf '%s\n' "${dynamic_section}" | grep -q '(RUNPATH)'; then
    fail "SDK consumer for ${target_id} uses DT_RUNPATH instead of transitive DT_RPATH: ${executable}"
  fi
}

run_native_consumer() {
  local executable="$1"
  local target_id="$2"

  if [[ "${target_id}" == x86_64-linux-* ]]; then
    "${executable}" || fail "native SDK consumer failed: ${executable}"
  fi
}

verify_cmake_consumer() {
  local sdk_root="$1"
  local target_id="$2"
  local compiler="$3"
  local readelf_bin="$4"
  local interpreter="$5"
  local runtime_rpath="$6"
  local consumer_dir="${tmp_root}/consumer-${target_id}"
  local version="$7"

  mkdir -p "${consumer_dir}"
  cat > "${consumer_dir}/CMakeLists.txt" <<'EOF'
cmake_minimum_required(VERSION 3.28)
project(pid0_consumer C)
set(CMAKE_C_STANDARD 90)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_C_EXTENSIONS OFF)
add_compile_options(-Wall -Wextra -Wpedantic -pedantic-errors -Werror)
find_package(pid0 ${PID0_EXPECTED_VERSION} EXACT CONFIG REQUIRED)
function(configure_bootlin_runtime target_name)
  target_link_options(
    ${target_name}
    PRIVATE
      "-Wl,--dynamic-linker,${PID0_BOOTLIN_ELF_INTERPRETER}"
      "-Wl,--disable-new-dtags"
      "-Wl,-rpath,${PID0_BOOTLIN_RUNTIME_RPATH}:${CMAKE_PREFIX_PATH}/lib"
  )
endfunction()
add_executable(pid0_static_consumer main.c)
target_link_libraries(pid0_static_consumer PRIVATE pid0::pid0_static)
configure_bootlin_runtime(pid0_static_consumer)
add_executable(pid0_shared_consumer main.c)
target_link_libraries(pid0_shared_consumer PRIVATE pid0::pid0_shared)
configure_bootlin_runtime(pid0_shared_consumer)

# Native FindPkgConfig preserves escaped paths and imported link closure.
find_package(PkgConfig REQUIRED)
set(ENV{PKG_CONFIG_PATH} "${CMAKE_PREFIX_PATH}/lib/pkgconfig")
set(ENV{PKG_CONFIG_LIBDIR} "${CMAKE_PREFIX_PATH}/lib/pkgconfig")
set(PKG_CONFIG_USE_CMAKE_PREFIX_PATH FALSE)
pkg_check_modules(PID0_PC REQUIRED IMPORTED_TARGET "pid0=${PID0_EXPECTED_VERSION}")
add_executable(pid0_pkgconfig_consumer main.c)
target_link_libraries(pid0_pkgconfig_consumer PRIVATE PkgConfig::PID0_PC)
configure_bootlin_runtime(pid0_pkgconfig_consumer)
set(PKG_CONFIG_ARGN --static)
set(CMAKE_FIND_LIBRARY_SUFFIXES .a)
pkg_check_modules(PID0_PC_STATIC REQUIRED IMPORTED_TARGET "pid0=${PID0_EXPECTED_VERSION}")
add_executable(pid0_pkgconfig_static_consumer main.c)
target_link_libraries(pid0_pkgconfig_static_consumer PRIVATE PkgConfig::PID0_PC_STATIC)
configure_bootlin_runtime(pid0_pkgconfig_static_consumer)
EOF
  cat > "${consumer_dir}/main.c" <<'EOF'
#include <pid0/pid0.h>
static int submain(int argc, char **argv) {
  (void)argc;
  (void)argv;
  return 0;
}
int main(int argc, char **argv) { return pid0_run(submain, argc, argv); }
EOF

  cmake -S "${consumer_dir}" -B "${consumer_dir}/build" -G Ninja \
    -DCMAKE_PREFIX_PATH="${sdk_root}" \
    -DCMAKE_C_COMPILER="${compiler}" \
    -DPID0_EXPECTED_VERSION="${version}" \
    -DPID0_BOOTLIN_ELF_INTERPRETER="${interpreter}" \
    -DPID0_BOOTLIN_RUNTIME_RPATH="${runtime_rpath}" >/dev/null
  cmake --build "${consumer_dir}/build" --parallel "${CMAKE_BUILD_PARALLEL_LEVEL:-2}" >/dev/null
  local consumer
  for consumer in pid0_static_consumer pid0_shared_consumer pid0_pkgconfig_consumer pid0_pkgconfig_static_consumer; do
    verify_bootlin_runtime "${consumer_dir}/build/${consumer}" "${target_id}" \
      "${readelf_bin}" "${interpreter}" "${runtime_rpath}"
    run_native_consumer "${consumer_dir}/build/${consumer}" "${target_id}"
    if [[ "${consumer}" == *static_consumer ]]; then
      if "${readelf_bin}" -d "${consumer_dir}/build/${consumer}" | grep -F 'Shared library: [libpid0.so' >/dev/null; then
        fail "static SDK consumer depends on shared libpid0: ${consumer}"
      fi
    fi
  done
}

verify_binary_archive() {
  local artifact_name="$1"
  local version="$2"
  local target_id="${artifact_name#libpid0-${version}-}"
  local archive_path="${dist_dir}/${artifact_name}"
  local root="libpid0-${version}-${target_id%.tar.gz}"
  local extract_dir="${tmp_root}/extract-${target_id%.tar.gz}"
  local sdk_root="${extract_dir}/${root}"
  local compiler=""
  local readelf_bin=""
  local interpreter=""
  local runtime_rpath=""
  local tool_description=""
  local nm_bin=""
  local exports=""

  mkdir -p "${extract_dir}"
  tar -xzf "${archive_path}" -C "${extract_dir}"

  local -a inventory=(include/pid0/pid0.h lib/libpid0.a lib/libpid0.so lib/libpid0.so.0
    "lib/libpid0.so.${version}" lib/cmake/pid0/pid0Config.cmake
    lib/cmake/pid0/pid0ConfigVersion.cmake lib/cmake/pid0/pid0Targets.cmake
    lib/cmake/pid0/pid0Targets-release.cmake lib/pkgconfig/pid0.pc
    share/doc/libpid0/LICENSE share/doc/libpid0/README.md)
  printf '%s\n' "${inventory[@]}" | LC_ALL=C sort > "${tmp_root}/expected-sdk"
  (cd "${sdk_root}"; find . \( -type f -o -type l \) -printf '%P\n' | LC_ALL=C sort) > "${tmp_root}/actual-sdk"
  cmp "${tmp_root}/expected-sdk" "${tmp_root}/actual-sdk" || fail "unexpected SDK inventory in ${artifact_name}"
  require_symlink "${archive_path}" "${root}/lib/libpid0.so" "libpid0.so.0"
  require_symlink "${archive_path}" "${root}/lib/libpid0.so.0" "libpid0.so.${version}"
  assert_root_owned "${archive_path}"

  scan_forbidden_paths "${sdk_root}" "${artifact_name}"
  tool_description="$("${script_dir}/discover_target_tools.sh" --target-id "${target_id%.tar.gz}" \
    --build-dir "${repo_root}/build/${target_id%.tar.gz}-release")"
  readelf_bin="$(sed -n 's/^READELF=//p' <<<"${tool_description}")"
  interpreter="$(sed -n 's/^INTERPRETER=//p' <<<"${tool_description}")"
  runtime_rpath="$(sed -n 's/^RUNTIME_RPATH=//p' <<<"${tool_description}")"
  verify_elf_metadata "${sdk_root}" "${artifact_name}" "${readelf_bin}"
  nm_bin="$(sed -n 's/^NM=//p' <<<"${tool_description}")"
  exports="$("${nm_bin}" -D --defined-only "${sdk_root}/lib/libpid0.so" | awk '{print $3}')"
  [[ "${exports}" == pid0_run ]] || fail "unexpected public exports in ${artifact_name}: ${exports}"
  "${readelf_bin}" -d "${sdk_root}/lib/libpid0.so" | grep -F '[libpid0.so.0]' >/dev/null ||
    fail "incorrect SONAME in ${artifact_name}"

  # Consumer proof uses an SDK moved away from its extraction prefix.
  mv "${sdk_root}" "${extract_dir}/relocated SDK=payload"
  sdk_root="${extract_dir}/relocated SDK=payload"

  compiler="$(sed -n 's/^CC=//p' <<<"${tool_description}")"
  if [[ -n "${compiler}" ]] && command -v "${compiler}" >/dev/null 2>&1; then
    verify_cmake_consumer "${sdk_root}" "${target_id%.tar.gz}" "${compiler}" \
      "${readelf_bin}" "${interpreter}" "${runtime_rpath}" "${version}"
  else
    fail "compiler unavailable for install-tree smoke: ${compiler:-<empty>} (${target_id%.tar.gz})"
  fi
}

verify_source_archive() {
  local artifact_name="$1"
  local version="$2"
  local archive_path="${dist_dir}/${artifact_name}"
  local extract_dir="${tmp_root}/source"
  local source_root="${extract_dir}/libpid0-${version}"
  local manifest_file="${source_root}/RELEASE_MANIFEST"
  local listed=""

  mkdir -p "${extract_dir}"
  tar -xzf "${archive_path}" -C "${extract_dir}"
  require_file "${source_root}/VERSION"
  require_file "${manifest_file}"
  [[ "$(cat "${source_root}/VERSION")" == "${version}" ]] ||
    fail "source archive VERSION does not match ${version}"

  while IFS= read -r listed; do
    [[ -e "${source_root}/${listed}" ]] || fail "source archive manifest lists missing file: ${listed}"
  done < "${manifest_file}"
  (
    cd "${source_root}"
    find . -mindepth 1 \( -type f -o -type l \) -printf '%P\n' | LC_ALL=C sort
  ) > "${tmp_root}/source-archive-files"
  cmp -s "${manifest_file}" "${tmp_root}/source-archive-files" ||
    fail "source archive payload does not exactly match RELEASE_MANIFEST"

  [[ ! -d "${source_root}/.git" ]] || fail "source archive contains .git"
  [[ ! -d "${source_root}/build" ]] || fail "source archive contains build"
  [[ ! -d "${source_root}/dist" ]] || fail "source archive contains dist"
  scan_forbidden_paths "${source_root}" "${artifact_name}"
}

verify_single_header() {
  local artifact_name="$1"
  local version="$2"
  local header_dir="${tmp_root}/single-header"
  local header_path="${tmp_root}/libpid0-${version}.h"

  mkdir -p "${header_dir}"
  header_path="${header_dir}/libpid0-${version}.h"
  gzip -cd "${dist_dir}/${artifact_name}" > "${header_path}"
  grep -F "Version: ${version}" "${header_path}" >/dev/null ||
    fail "single-header artifact does not contain expected version"
  grep -F "int pid0_run(pid0_submain_fn submain, int argc, char **argv)" "${header_path}" >/dev/null ||
    fail "single-header artifact missing public API"
  scan_forbidden_paths "${header_dir}" "${artifact_name}"
  local tools compiler interpreter runtime_rpath
  tools="$("${script_dir}/discover_target_tools.sh" --target-id x86_64-linux-gnu --build-dir "${repo_root}/build/release")"
  compiler="$(sed -n 's/^CC=//p' <<<"${tools}")"
  interpreter="$(sed -n 's/^INTERPRETER=//p' <<<"${tools}")"
  runtime_rpath="$(sed -n 's/^RUNTIME_RPATH=//p' <<<"${tools}")"
  cat > "${header_dir}/main.c" <<EOF
#define PID0_IMPLEMENTATION
#include "libpid0-${version}.h"
static int submain(int argc, char **argv) {
  (void)argc;
  (void)argv;
  return 0;
}
int main(int argc, char **argv) { return pid0_run(submain, argc, argv); }
EOF
  "${compiler}" -std=c89 -Wall -Wextra -Wpedantic -pedantic-errors -Werror "${header_dir}/main.c" \
    "-Wl,--dynamic-linker,${interpreter}" -Wl,--disable-new-dtags \
    "-Wl,-rpath,${runtime_rpath}" -o "${header_dir}/consumer"
  "${header_dir}/consumer" || fail 'shipped single-header consumer failed'
}

main() {
  local checksum_count=0
  local checksum_file=""
  local artifact=""
  local version=""
  local -a listed_artifacts=()
  local release_artifact=""
  local previous=""

  [[ -d "${dist_dir}" ]] || fail "missing dist directory: ${dist_dir}"
  checksum_count="$(find "${dist_dir}" -mindepth 1 -maxdepth 1 -type f -name 'libpid0-*-CHECKSUMS' | wc -l)"
  [[ "${checksum_count}" == "1" ]] || fail "expected exactly one checksum manifest in ${dist_dir}, found ${checksum_count}"
  checksum_file="$(find "${dist_dir}" -mindepth 1 -maxdepth 1 -type f -name 'libpid0-*-CHECKSUMS' -print)"
  scan_forbidden_paths "${checksum_file}" "$(basename -- "${checksum_file}")"
  [[ "$(basename -- "${checksum_file}")" =~ ^libpid0-([0-9]+\.[0-9]+\.[0-9]+)-CHECKSUMS$ ]] ||
    fail 'checksum manifest name must contain its exact version'
  version="${BASH_REMATCH[1]}"

  mapfile -t listed_artifacts < <(awk '{ print $2 }' "${checksum_file}" | LC_ALL=C sort)
  ((${#listed_artifacts[@]} > 0)) || fail 'checksum manifest is empty'
  for artifact in "${listed_artifacts[@]}"; do
    [[ "$(artifact_version "${artifact}")" == "${version}" ]] ||
      fail "checksum artifact version differs from manifest version: ${artifact}"
    [[ "${artifact}" != "${previous}" ]] || fail "duplicate checksum artifact: ${artifact}"
    previous="${artifact}"
  done

  (
    cd "${dist_dir}"
    sha256sum -c "$(basename -- "${checksum_file}")" >/dev/null
  )

  while IFS= read -r release_artifact; do
    [[ "${release_artifact}" == "$(basename -- "${checksum_file}")" ]] && continue
    [[ "$(artifact_version "${release_artifact}")" == "${version}" ]] ||
      fail "stale release artifact for a different version: ${release_artifact}"
    printf '%s\n' "${listed_artifacts[@]}" | grep -Fx "${release_artifact}" >/dev/null ||
      fail "release-looking artifact is missing from checksum manifest: ${release_artifact}"
  done < <(find "${dist_dir}" -mindepth 1 -maxdepth 1 -type f \( -name 'libpid0-*.tar.gz' -o -name 'libpid0-*.h.gz' -o -name 'libpid0-*.h' -o -name 'libpid0-*-CHECKSUMS' \) -printf '%f\n' | LC_ALL=C sort)

  [[ ! -e "${dist_dir}/SHA256SUMS" ]] ||
    fail "deprecated checksum manifest must not be present: ${dist_dir}/SHA256SUMS"

  mkdir -p "${repo_root}/build"
  tmp_root="$(mktemp -d "${repo_root}/build/package-verify.XXXXXX")"

  for artifact in "${listed_artifacts[@]}"; do
    require_file "${dist_dir}/${artifact}"
    case "${artifact}" in
      "libpid0-${version}.tar.gz")
        verify_source_archive "${artifact}" "${version}"
        ;;
      "libpid0-${version}.h.gz")
        verify_single_header "${artifact}" "${version}"
        ;;
      "libpid0-${version}-"*.tar.gz)
        verify_binary_archive "${artifact}" "${version}"
        ;;
      *)
        fail "unexpected checksum-listed artifact: ${artifact}"
        ;;
    esac
  done

  printf 'package-verify.sh: package verification ok\n'
}

if [[ "${1:-}" == "--verify-paths" ]]; then
  [[ "$#" == "3" ]] || fail "usage: $0 --verify-paths <scan-root> <artifact-name>"
  scan_forbidden_paths "$2" "$3"
  exit 0
fi
if [[ "${1:-}" == "--verify-elf" ]]; then
  [[ "$#" == 4 ]] || fail 'usage: package-verify.sh --verify-elf <root> <artifact> <readelf>'
  verify_elf_metadata "$2" "$3" "$4"
  exit 0
fi

main "$@"
