#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd -P -- "${script_dir}/.." && pwd)"
source "${script_dir}/lib/package-inventory.sh"
dist_dir=""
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
  [[ -f "$1" && ! -L "$1" ]] || fail "missing or non-regular file: $1"
}

require_symlink() {
  [[ "$(readlink -- "$1")" == "$2" ]] || fail "incorrect SDK symlink: $1 (expected $2)"
}

assert_root_owned() {
  local archive_path="$1"

  tar --numeric-owner -tvzf "${archive_path}" | awk '$2 != "0/0" { exit 1 }' ||
    fail "${archive_path} contains non-root owner/group metadata"
}

scan_forbidden_paths() {
  local scan_root="$1"
  local artifact_name="$2"
  local dependency_cache="${CPKT_DEPENDENCY_CACHE:-${XDG_CACHE_HOME:-${HOME}/.cache}/cpkt/deps}"
  local toolchain_cache="${CPKT_TOOLCHAIN_CACHE:-${XDG_CACHE_HOME:-${HOME}/.cache}/cpkt/toolchains}"
  local forbidden_path=""
  local -a patterns=()
  local grep_output=""

  for forbidden_path in "${repo_root}" "${HOME}" "${dependency_cache}" "${toolchain_cache}"; do
    patterns+=(-e "${forbidden_path}")
  done

  if grep_output="$(grep -r -a -l -F "${patterns[@]}" -- "${scan_root}")"; then
    printf '%s\n' "${grep_output}" >&2
    fail "${artifact_name} contains local path material"
  elif [[ "$?" != 1 ]]; then
    fail "could not scan ${artifact_name} for local paths"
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
    if grep -Eq '\(NEEDED\).*\[lib(asan|ubsan|tsan|lsan)\.so' <<<"${metadata}"; then
      fail "${artifact_name} ships an instrumented ELF file: ${elf_path}"
    fi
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
string(REGEX MATCH "^[0-9]+" package_major "${PID0_EXPECTED_VERSION}")
math(EXPR next_major "${package_major} + 1")
find_package(pid0 "${next_major}.0.0" QUIET CONFIG PATHS "${CMAKE_PREFIX_PATH}" NO_DEFAULT_PATH)
if(pid0_FOUND)
  message(FATAL_ERROR "Installed pid0 satisfied a newer release line")
endif()
find_package(pid0 "${package_major}.0.0" CONFIG REQUIRED PATHS "${CMAKE_PREFIX_PATH}" NO_DEFAULT_PATH)
if(NOT pid0_VERSION STREQUAL PID0_EXPECTED_VERSION)
  message(FATAL_ERROR "Unexpected installed version: ${pid0_VERSION}")
endif()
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
  local expected_license="$3"
  local target_id="${artifact_name#libpid0-${version}-}"
  target_id="${target_id%.tar.gz}"
  local archive_path="${dist_dir}/${artifact_name}"
  local root="libpid0-${version}-${target_id}"
  local extract_dir="${tmp_root}/extract-${target_id}"
  local sdk_root="${extract_dir}/${root}"
  local compiler=""
  local readelf_bin=""
  local interpreter=""
  local runtime_rpath=""
  local tool_description=""
  local nm_bin=""
  local exports="" machine libc shared_headers dynamic_section member

  mkdir -p "${extract_dir}"
  tar -xzf "${archive_path}" -C "${extract_dir}"

  [[ "$(find "${extract_dir}" -mindepth 1 -maxdepth 1 -printf '%f\n')" == "${root}" && ! -L "${sdk_root}" ]] ||
    fail "unexpected archive root in ${artifact_name}"
  local -a inventory=(include include/pid0 lib lib/cmake lib/cmake/pid0 lib/pkgconfig share share/doc share/doc/libpid0
    include/pid0/pid0.h lib/libpid0.a lib/libpid0.so lib/libpid0.so.0
    "lib/libpid0.so.${version}" lib/cmake/pid0/pid0Config.cmake
    lib/cmake/pid0/pid0ConfigVersion.cmake lib/cmake/pid0/pid0Targets.cmake
    lib/cmake/pid0/pid0Targets-release.cmake lib/pkgconfig/pid0.pc
    share/doc/libpid0/LICENSE share/doc/libpid0/README.md)
  printf '%s\n' "${inventory[@]}" | LC_ALL=C sort > "${tmp_root}/expected-sdk"
  (cd "${sdk_root}"; find . -mindepth 1 -printf '%P\n' | LC_ALL=C sort) > "${tmp_root}/actual-sdk"
  cmp "${tmp_root}/expected-sdk" "${tmp_root}/actual-sdk" || fail "unexpected SDK inventory in ${artifact_name}"
  for member in "${inventory[@]}"; do
    case "$member" in
      lib/libpid0.so) require_symlink "${sdk_root}/$member" libpid0.so.0 ;;
      lib/libpid0.so.0) require_symlink "${sdk_root}/$member" "libpid0.so.${version}" ;;
      include|include/pid0|lib|lib/cmake|lib/cmake/pid0|lib/pkgconfig|share|share/doc|share/doc/libpid0)
        [[ -d "${sdk_root}/$member" && ! -L "${sdk_root}/$member" ]] || fail "not an SDK directory: $member" ;;
      *) require_file "${sdk_root}/$member" ;;
    esac
  done
  cmp -s "${expected_license}" "${sdk_root}/share/doc/libpid0/LICENSE" ||
    fail "incorrect SDK license in ${artifact_name}"
  assert_root_owned "${archive_path}"

  scan_forbidden_paths "${sdk_root}" "${artifact_name}"
  tool_description="$("${script_dir}/discover_target_tools.sh" --target-id "${target_id}" \
    --build-dir "${repo_root}/build/${target_id}-release")"
  readelf_bin="$(sed -n 's/^READELF=//p' <<<"${tool_description}")"
  interpreter="$(sed -n 's/^INTERPRETER=//p' <<<"${tool_description}")"
  runtime_rpath="$(sed -n 's/^RUNTIME_RPATH=//p' <<<"${tool_description}")"
  verify_elf_metadata "${sdk_root}" "${artifact_name}" "${readelf_bin}"
  nm_bin="$(sed -n 's/^NM=//p' <<<"${tool_description}")"
  exports="$("${nm_bin}" -D --defined-only "${sdk_root}/lib/libpid0.so" | awk '{print $3}')"
  [[ "${exports}" == pid0_run ]] || fail "unexpected public exports in ${artifact_name}: ${exports}"
  case "${target_id}" in
    x86_64-*) machine='Advanced Micro Devices X86-64' ;;
    aarch64-*) machine=AArch64 ;;
    armhf-*) machine=ARM ;;
  esac
  shared_headers="$(LC_ALL=C "${readelf_bin}" -h "${sdk_root}/lib/libpid0.so")"
  [[ "$(sed -n 's/^ *Machine: *//p' <<<"${shared_headers}")" == "${machine}" ]] ||
    fail "incorrect ELF machine in ${artifact_name}"
  if [[ "${target_id}" == armhf-* && "${shared_headers}" != *'hard-float ABI'* ]]; then
    fail "incorrect ARM float ABI in ${artifact_name}"
  fi
  case "${target_id}" in
    *-gnu) libc=libc.so.6 ;;
    *-musl) libc=libc.so ;;
  esac
  dynamic_section="$("${readelf_bin}" -d "${sdk_root}/lib/libpid0.so")"
  grep -E '\(SONAME\).*\[libpid0\.so\.0\]' <<<"${dynamic_section}" >/dev/null ||
    fail "incorrect SONAME in ${artifact_name}"
  grep -F "Shared library: [${libc}]" <<<"${dynamic_section}" >/dev/null ||
    fail "incorrect libc dependency in ${artifact_name}"

  # Consumer proof uses an SDK moved away from its extraction prefix.
  mv "${sdk_root}" "${extract_dir}/relocated SDK=payload"
  sdk_root="${extract_dir}/relocated SDK=payload"

  compiler="$(sed -n 's/^CC=//p' <<<"${tool_description}")"
  if [[ -n "${compiler}" ]] && command -v "${compiler}" >/dev/null 2>&1; then
    verify_cmake_consumer "${sdk_root}" "${target_id}" "${compiler}" \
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
  local listed path link resolved reserved component
  local -a components

  mkdir -p "${extract_dir}"
  tar -xzf "${archive_path}" -C "${extract_dir}"
  [[ "$(find "${extract_dir}" -mindepth 1 -maxdepth 1 -printf '%f\n')" == "libpid0-${version}" && ! -L "${source_root}" ]] ||
    fail "unexpected archive root in ${artifact_name}"
  for reserved in .git build dist .cache; do
    [[ ! -e "${source_root}/${reserved}" && ! -L "${source_root}/${reserved}" ]] ||
      fail "source archive contains ${reserved}"
  done
  require_file "${source_root}/VERSION"
  require_file "${manifest_file}"
  require_file "${source_root}/LICENSE"
  [[ "$(cat "${source_root}/VERSION")" == "${version}" ]] ||
    fail "source archive VERSION does not match ${version}"

  (
    cd "${source_root}"
    find . -mindepth 1 \( -type f -o -type l \) -printf '%P\n' | LC_ALL=C sort
  ) > "${tmp_root}/source-archive-files"
  cmp -s "${manifest_file}" "${tmp_root}/source-archive-files" ||
    fail "source archive payload does not exactly match RELEASE_MANIFEST"

  while IFS= read -r listed; do
    path="${source_root}/${listed}"
    if [[ -L "${path}" ]]; then
      link="$(readlink -- "${path}")" || fail "cannot read source symlink: ${listed}"
      [[ "${link}" != /* ]] || fail "source symlink must be relative: ${listed}"
      # Check each step so a link cannot exit and re-enter under the original root name.
      IFS=/ read -r -a components <<< "${link}"
      resolved="${path%/*}"
      for component in "${components[@]}"; do
        resolved="$(realpath -e -- "${resolved}/${component}")" ||
          fail "cannot resolve source symlink: ${listed}"
        [[ "${resolved}" == "${source_root}" || "${resolved}" == "${source_root}/"* ]] ||
          fail "source symlink escapes the archive: ${listed}"
      done
      [[ -e "${path}" ]] || fail "cannot resolve source symlink: ${listed}"
    fi
  done < "${manifest_file}"

  scan_forbidden_paths "${source_root}" "${artifact_name}"
}

smoke_source_archive() {
  local source_root=$1 version=$2 diagnostics log
  if "${script_dir}/test_release_from_source.sh" "$source_root" "$version" 2>&1 | tee "${tmp_root}/source-smoke.log"; then
    return
  fi

  diagnostics=$(mktemp -d "${repo_root}/build/source-smoke-logs.XXXXXX")
  cp -- "${tmp_root}/source-smoke.log" "$diagnostics/"
  for log in "$source_root/build/release/CMakeFiles/CMakeConfigureLog.yaml" \
      "$source_root/build/release/Testing/Temporary/LastTest.log"; do
    if [[ -f "$log" ]]; then
      cp -- "$log" "$diagnostics/"
    fi
  done
  fail "source archive reconstruction failed; diagnostics: $diagnostics"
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
  tools="$("${script_dir}/discover_target_tools.sh" --target-id x86_64-linux-gnu --build-dir "${repo_root}/build/x86_64-linux-gnu-release")"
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
  local scope="${1:-all}" smoke="${2:-}" checksum_file artifact version='' release_artifact line path
  local manifest_line='^[0-9a-f]{64}  (libpid0-[0-9A-Za-z._-]+)$'
  local version_component='(0|[1-9][0-9]*)'
  local -a manifests members
  local -A expected listed
  case "$scope" in
    all|rehearsal|gnu|musl|source|header) ;;
    *) fail 'usage: package-verify.sh [all|rehearsal|gnu|musl|source|header] [--source-smoke]' ;;
  esac
  if [[ -n "$smoke" ]]; then
    [[ "$smoke" == --source-smoke && "$scope" =~ ^(all|rehearsal|source)$ ]] ||
      fail '--source-smoke requires all, rehearsal or source'
  fi
  (($# <= 2)) || fail 'too many arguments'
  if [[ "$scope" != all ]]; then
    version="$("${script_dir}/release_version.sh")"
  fi
  dist_dir="$(pid0_package_dir "${repo_root}" "$scope" "$version")"
  for path in "${repo_root}/build" "${dist_dir}"; do
    [[ "$(realpath -m -- "$path")" == "$path" ]] || fail "refusing borrowed path: $path"
  done
  [[ -d "${dist_dir}" ]] || fail "missing artifact directory: ${dist_dir}"
  shopt -s nullglob
  manifests=("${dist_dir}"/libpid0-*-CHECKSUMS)
  ((${#manifests[@]} == 1)) || fail "expected exactly one checksum manifest in ${dist_dir}"
  checksum_file="${manifests[0]}"
  require_file "${checksum_file}"
  [[ "${checksum_file##*/}" =~ ^libpid0-(${version_component}\.${version_component}\.${version_component})-CHECKSUMS$ ]] ||
    fail 'checksum manifest name must contain its exact X.Y.Z version without leading zeroes'
  [[ -z "$version" || "$version" == "${BASH_REMATCH[1]}" ]] ||
    fail 'checksum manifest version does not match the selected version'
  version="${BASH_REMATCH[1]}"
  mapfile -t members < <(pid0_package_members "$scope" "$version")
  for artifact in "${members[@]}"; do
    expected["$artifact"]=1
  done
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ $manifest_line ]] || fail "malformed checksum entry in ${checksum_file}"
    artifact="${BASH_REMATCH[1]}"
    [[ ${expected[$artifact]:-} == 1 ]] || fail "unexpected checksum artifact for $scope $version: $artifact"
    [[ ${listed[$artifact]:-} != 1 ]] || fail "duplicate checksum artifact: $artifact"
    listed["$artifact"]=1
  done < "${checksum_file}"
  for artifact in "${members[@]}"; do
    [[ ${listed[$artifact]:-} == 1 ]] || fail "required artifact is missing from checksum manifest: $artifact"
    require_file "${dist_dir}/$artifact"
  done

  for release_artifact in "${dist_dir}"/libpid0-*.{tar.gz,h.gz,h}; do
    artifact="${release_artifact##*/}"
    [[ ${listed[$artifact]:-} == 1 ]] || fail "unlisted artifact in ${dist_dir}: $artifact"
  done

  [[ ! -e "${dist_dir}/SHA256SUMS" && ! -L "${dist_dir}/SHA256SUMS" ]] ||
    fail "deprecated checksum manifest must not be present: ${dist_dir}/SHA256SUMS"

  (cd "${dist_dir}"; sha256sum --strict -c "${checksum_file##*/}")
  mkdir -p "${repo_root}/build"
  tmp_root="$(mktemp -d "${repo_root}/build/package-verify.XXXXXX")"
  local source_root="${tmp_root}/source/libpid0-${version}"
  local expected_license="${repo_root}/LICENSE"
  case "$scope" in
    all|rehearsal) expected_license="${source_root}/LICENSE" ;;
  esac

  for artifact in "${members[@]}"; do
    case "${artifact}" in
      "libpid0-${version}.tar.gz")
        verify_source_archive "${artifact}" "${version}"
        ;;
      "libpid0-${version}.h.gz")
        verify_single_header "${artifact}" "${version}"
        ;;
      "libpid0-${version}-"*.tar.gz)
        verify_binary_archive "${artifact}" "${version}" "${expected_license}"
        ;;
      *)
        fail "unexpected checksum-listed artifact: ${artifact}"
        ;;
    esac
  done
  if [[ "$smoke" == --source-smoke ]]; then
    smoke_source_archive "${source_root}" "${version}"
  fi
  printf 'package-verify.sh: %s %s verified in %s\n' "$scope" "$version" "${dist_dir}"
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
