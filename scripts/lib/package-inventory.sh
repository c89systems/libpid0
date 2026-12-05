#!/usr/bin/env bash
# Shared by the artifact producer and verifier. Scope names select owned output.
pid0_sdk_targets=(
  x86_64-linux-gnu x86_64-linux-musl
  aarch64-linux-gnu aarch64-linux-musl
  armhf-linux-gnu armhf-linux-musl
)

pid0_package_members() {
  local scope=$1 version=$2 target
  case "$scope" in
    all|rehearsal|source) printf 'libpid0-%s.tar.gz\n' "$version" ;;
  esac
  for target in "${pid0_sdk_targets[@]}"; do
    case "$scope:$target" in
      all:*|rehearsal:*|gnu:*-gnu|musl:*-musl)
        printf 'libpid0-%s-%s.tar.gz\n' "$version" "$target" ;;
    esac
  done
  case "$scope" in
    all|rehearsal|header) printf 'libpid0-%s.h.gz\n' "$version" ;;
  esac
}

pid0_package_dir() {
  local root=$1 scope=$2 version=$3
  case "$scope" in
    all) printf '%s/dist\n' "$root" ;;
    rehearsal|gnu|musl|source|header) printf '%s/build/package/%s/%s\n' "$root" "$scope" "$version" ;;
  esac
}
