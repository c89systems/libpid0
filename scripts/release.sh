#!/usr/bin/env bash
set -euo pipefail
script_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd -P -- "$script_dir/.." && pwd)
cd "$repo_root"
fail() { printf 'release.sh: %s\n' "$*" >&2; exit 1; }
[[ -z "${PID0_VERSION_OVERRIDE:-}" ]] || fail 'candidate version overrides are forbidden for release'
[[ "$(git rev-parse --show-toplevel)" == "$repo_root" ]] || fail 'release requires the owning Git checkout'
default_ref=$(git symbolic-ref --quiet refs/remotes/origin/HEAD) || fail 'resolve origin/HEAD before releasing'
default_branch=${default_ref#refs/remotes/origin/}
branch=$(git symbolic-ref --quiet --short HEAD) || fail 'release requires an attached default branch'
[[ "$branch" == "$default_branch" ]] || fail "release requires default branch $default_branch; current branch is $branch"
worktree_status=$(git status --porcelain --untracked-files=all) || fail 'cannot inspect the worktree'
[[ -z "$worktree_status" ]] || fail 'release requires a clean committed worktree'
git verify-commit HEAD || fail 'release requires a verified signature on the final commit'
version=$("$script_dir/release_version.sh")
tag_ref="refs/tags/v$version"
[[ -z "$(git symbolic-ref -q "$tag_ref" || true)" &&
   "$(git cat-file -t "$tag_ref" 2>/dev/null || true)" == commit &&
   "$(git rev-parse "$tag_ref")" == "$(git rev-parse HEAD)" ]] ||
  fail 'release requires one exact lightweight vX.Y.Z tag on HEAD'
(( $# <= 1 )) || fail 'usage: release.sh [--check]'
case "${1:-}" in
  --check) exit 0 ;;
  '') ;;
  *) fail 'usage: release.sh [--check]' ;;
esac
make clean
make lifecycle-checks
exec "${script_dir}/package.sh" all --source-smoke
