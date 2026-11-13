#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd -- "${script_dir}/.." && pwd)"
dist_dir="${repo_root}/dist"
workspace_dir="${repo_root}/build"
cd "${repo_root}"
for output in build dist .cache; do
  [[ ! -L "$output" ]] || { printf 'package.sh: refusing borrowed %s/\n' "$output" >&2; exit 1; }
done
export CMAKE_BUILD_PARALLEL_LEVEL="${CMAKE_BUILD_PARALLEL_LEVEL:-2}"
source "${script_dir}/lib/archive.sh"
package_stage=""
trap '[[ -z "$package_stage" ]] || rm -rf -- "$package_stage"' EXIT

target_presets=(
  x86_64-linux-musl-release
  x86_64-linux-gnu-release
  aarch64-linux-musl-release
  aarch64-linux-gnu-release
  armhf-linux-musl-release
  armhf-linux-gnu-release
)

cache_value() {
  local cache_path="$1"
  local key="$2"
  local value=""

  value="$(awk -F= -v key="${key}" '$1 ~ "^" key ":" { print $2; exit }' "${cache_path}")"
  if [[ -z "${value}" ]]; then
    printf 'package.sh: missing %s in %s\n' "${key}" "${cache_path}" >&2
    exit 1
  fi
  printf '%s\n' "${value}"
}

release_version() {
  "${script_dir}/release_version.sh"
}

build_single_header() {
  "${script_dir}/configure.sh" release
  cmake --build --preset release --target package-single-header
  cp "${repo_root}/build/release/generated/dist/libpid0-$(release_version).h.gz" "${dist_dir}/"
}

build_binary_sdk() {
  local configure_preset="$1"
  local build_dir="${repo_root}/build/${configure_preset}"
  local cache_path="${build_dir}/CMakeCache.txt"
  local version=""
  local target_id=""
  local archive_path=""
  local stage_dir=""
  local payload_root=""

  "${script_dir}/configure.sh" "${configure_preset}"
  cmake --build --preset "${configure_preset}"

  version="$(cache_value "${cache_path}" CMAKE_PROJECT_VERSION)"
  target_id="$(cache_value "${cache_path}" PID0_TARGET_ID)"
  archive_path="${dist_dir}/libpid0-${version}-${target_id}.tar.gz"
  mkdir -p "${workspace_dir}"
  stage_dir="$(mktemp -d "${workspace_dir}/package-stage.XXXXXX")"
  package_stage="${stage_dir}"
  payload_root="${stage_dir}/libpid0-${version}-${target_id}"

  cmake --install "${build_dir}" --prefix "${payload_root}"
  pid0_archive "${stage_dir}" "libpid0-${version}-${target_id}" "${archive_path}"
  rm -rf "${stage_dir}"
  package_stage=""
}

stage_source_archive() {
  local version="$1"
  local stage_dir="$2"
  local payload_root="${stage_dir}/libpid0-${version}"
  local manifest_path="${payload_root}/RELEASE_MANIFEST"
  local manifest_entries="${stage_dir}/release-manifest-entries"
  local file_path=""

  mkdir -p "${payload_root}"
  if [[ "$(git -C "${repo_root}" rev-parse --show-toplevel 2>/dev/null || true)" == "${repo_root}" ]]; then
    git -C "${repo_root}" ls-files --cached > "${manifest_entries}"
  elif [[ -f "${repo_root}/RELEASE_MANIFEST" ]]; then
    sed '/^VERSION$/d; /^RELEASE_MANIFEST$/d' "${repo_root}/RELEASE_MANIFEST" > "${manifest_entries}"
  else
    printf 'package.sh: source requires an owning Git checkout or RELEASE_MANIFEST\n' >&2
    exit 1
  fi

  while IFS= read -r file_path; do
    mkdir -p "${payload_root}/$(dirname -- "${file_path}")"
    cp -p "${repo_root}/${file_path}" "${payload_root}/${file_path}"
  done < "${manifest_entries}"

  printf '%s\n' "VERSION" "RELEASE_MANIFEST" >> "${manifest_entries}"
  LC_ALL=C sort -o "${manifest_path}" "${manifest_entries}"
  printf '%s\n' "${version}" > "${payload_root}/VERSION"
}

build_source_archive() {
  local version="$1"
  local stage_dir=""
  local archive_path="${dist_dir}/libpid0-${version}.tar.gz"

  mkdir -p "${workspace_dir}"
  stage_dir="$(mktemp -d "${workspace_dir}/package-source.XXXXXX")"
  package_stage="${stage_dir}"
  stage_source_archive "${version}" "${stage_dir}"
  pid0_archive "${stage_dir}" "libpid0-${version}" "${archive_path}"
  rm -rf "${stage_dir}"
  package_stage=""
}

write_checksums() {
  local version="$1"
  cmake -DPID0_ROOT="${repo_root}" -DPID0_VERSION="${version}" -P "${repo_root}/cmake/package_checksums.cmake"
}

selected_presets() {
  local variant="$1"
  local preset=""

  case "${variant}" in
    source) return 0 ;;
    all)
      printf '%s\n' "${target_presets[@]}"
      ;;
    musl)
      for preset in "${target_presets[@]}"; do
        if [[ "${preset}" == *-musl-release ]]; then printf '%s\n' "${preset}"; fi
      done
      ;;
    gnu|glibc)
      for preset in "${target_presets[@]}"; do
        if [[ "${preset}" == *-gnu-release ]]; then printf '%s\n' "${preset}"; fi
      done
      ;;
    *)
      printf 'usage: %s [all|musl|gnu|source]\n' "$0" >&2
      exit 2
      ;;
  esac
}

main() {
  local variant="${1:-all}"
  local version=""
  local preset=""

  # Resolve arguments before any producers. Warm packaging preserves other artifacts.
  selected_presets "${variant}" > /dev/null
  mkdir -p "${dist_dir}"
  version="$(release_version)"
  if [[ "${variant}" != source ]]; then
    build_single_header
  fi
  build_source_archive "${version}"

  while IFS= read -r preset; do
    build_binary_sdk "${preset}"
  done < <(selected_presets "${variant}")

  write_checksums "${version}"
  "${script_dir}/package-verify.sh"
}

main "$@"
