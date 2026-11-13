#!/usr/bin/env bash
# One rootless Podman store per checkout; no global images, services or host edits.
pid0_prepare_podman() {
  local root=$1
  command -v podman >/dev/null 2>&1 || { printf 'libpid0: rootless Podman is required\n' >&2; return 1; }
  [[ ! -L "$root/build" ]] || { printf 'libpid0: refusing a borrowed build directory\n' >&2; return 1; }
  mkdir -p "$root/build/podman/"{storage,run,tmp}
  PID0_PODMAN=(podman --root "$root/build/podman/storage" --runroot "$root/build/podman/run"
    --tmpdir "$root/build/podman/tmp" --events-backend=file)
  local rootless
  rootless=$("${PID0_PODMAN[@]}" info --format '{{.Host.Security.Rootless}}') || return
  [[ "$rootless" == true ]] || { printf 'libpid0: Podman must run rootlessly\n' >&2; return 1; }
}
