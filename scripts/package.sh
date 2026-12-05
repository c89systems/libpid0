#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd -P -- "${script_dir}/.." && pwd)"
workspace_dir="${repo_root}/build"
cd "${repo_root}"
source "${script_dir}/lib/archive.sh"
source "${script_dir}/lib/package-inventory.sh"
package_stage=""
trap '[[ -z "$package_stage" ]] || rm -rf -- "$package_stage"' EXIT

fail() {
  printf 'package.sh: %s\n' "$*" >&2
  exit 1
}

configure_sdk() {
  local preset=$1 version=$2
  local cache="${workspace_dir}/$preset/CMakeCache.txt"
  [[ "$(realpath -m -- "$cache")" == "$cache" ]] || fail "refusing borrowed build state: $cache"
  "${script_dir}/configure.sh" "$preset"
  grep -Fxq "CMAKE_PROJECT_VERSION:STATIC=$version" "$cache" ||
    fail "configured package version does not match $version in $cache"
  grep -Fxq "PID0_TARGET_ID:STRING=${preset%-release}" "$cache" ||
    fail "configured SDK target does not match ${preset%-release} in $cache"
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
    git -C "${repo_root}" ls-files --cached -- . \
      ':(top,literal,exclude)VERSION' ':(top,literal,exclude)RELEASE_MANIFEST' > "${manifest_entries}"
  elif [[ -f "${repo_root}/RELEASE_MANIFEST" ]]; then
    sed '/^VERSION$/d; /^RELEASE_MANIFEST$/d' "${repo_root}/RELEASE_MANIFEST" > "${manifest_entries}"
  else
    printf 'package.sh: source requires an owning Git checkout or RELEASE_MANIFEST\n' >&2
    exit 1
  fi

  while IFS= read -r file_path; do
    mkdir -p "${payload_root}/$(dirname -- "${file_path}")"
    cp -pP "${repo_root}/${file_path}" "${payload_root}/${file_path}"
  done < "${manifest_entries}"

  printf '%s\n' "VERSION" "RELEASE_MANIFEST" >> "${manifest_entries}"
  LC_ALL=C sort -o "${manifest_path}" "${manifest_entries}"
  printf '%s\n' "${version}" > "${payload_root}/VERSION"
}

main() {
  local scope="${1:-all}" smoke="${2:-}" version output manifest artifact preset stage header path
  local -a members targets
  [[ "$scope" != glibc ]] || scope=gnu
  case "$scope" in
    all|rehearsal|gnu|musl|source|header) ;;
    *) fail 'usage: package.sh [all|rehearsal|gnu|musl|source|header] [--source-smoke]' ;;
  esac
  if [[ -n "$smoke" ]]; then
    [[ "$smoke" == --source-smoke && "$scope" =~ ^(all|rehearsal|source)$ ]] ||
      fail '--source-smoke requires all, rehearsal or source'
  fi
  (($# <= 2)) || fail 'too many arguments'
  version="$("${script_dir}/release_version.sh")"
  output="$(pid0_package_dir "$repo_root" "$scope" "$version")"
  manifest="libpid0-$version-CHECKSUMS"
  header="libpid0-$version.h.gz"
  for path in "$workspace_dir" "$repo_root/.cache" "$output"; do
    [[ "$(realpath -m -- "$path")" == "$path" ]] || fail "refusing borrowed output: $path"
  done

  shopt -s nullglob
  for path in "$output"/libpid0-*-CHECKSUMS; do
    [[ "${path##*/}" == "$manifest" ]] || fail "stale checksum manifest in $output: ${path##*/}"
  done
  export CMAKE_BUILD_PARALLEL_LEVEL="${CMAKE_BUILD_PARALLEL_LEVEL:-2}"
  mkdir -p "$workspace_dir"
  package_stage="$(mktemp -d "$workspace_dir/package-stage.XXXXXX")"
  stage="$package_stage/artifacts"
  mkdir "$stage"
  mapfile -t members < <(pid0_package_members "$scope" "$version")

  if [[ "$scope" == header ]]; then
    configure_sdk x86_64-linux-gnu-release "$version"
    cmake --build --preset x86_64-linux-gnu-release --target package-single-header
    cp "$workspace_dir/x86_64-linux-gnu-release/generated/dist/$header" "$stage/"
  fi
  for artifact in "${members[@]}"; do
    case "$artifact" in
      "libpid0-$version.tar.gz")
        stage_source_archive "$version" "$package_stage"
        pid0_archive "$package_stage" "libpid0-$version" "$stage/$artifact" ;;
      "$header") ;; # The native GNU SDK shares its build with the header generator.
      *)
        preset="${artifact#libpid0-$version-}"
        preset="${preset%.tar.gz}-release"
        targets=(all)
        if [[ "$preset" == x86_64-linux-gnu-release && "$scope" =~ ^(all|rehearsal)$ ]]; then
          targets+=(package-single-header)
        fi
        configure_sdk "$preset" "$version"
        cmake --build --preset "$preset" --target "${targets[@]}"
        if ((${#targets[@]} > 1)); then
          cp "$workspace_dir/$preset/generated/dist/$header" "$stage/"
        fi
        cmake --install "$workspace_dir/$preset" --prefix "$package_stage/${artifact%.tar.gz}"
        pid0_archive "$package_stage" "${artifact%.tar.gz}" "$stage/$artifact" ;;
    esac
  done

  mkdir -p "$output"
  (cd "$stage"; sha256sum -- "${members[@]}" > "$manifest")
  for artifact in "${members[@]}"; do
    mv -fT -- "$stage/$artifact" "$output/$artifact"
  done
  mv -fT -- "$stage/$manifest" "$output/$manifest"
  "${script_dir}/package-verify.sh" "$scope" ${smoke:+"$smoke"}
}

main "$@"
