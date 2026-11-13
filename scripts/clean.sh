#!/usr/bin/env bash
set -euo pipefail
script_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd -P -- "$script_dir/.." && pwd)
case "${1:-all}" in
  all) paths=(build dist .cache scripts/__pycache__) ;;
  dist) paths=(dist) ;;
  *) printf 'usage: clean.sh [all|dist]\n' >&2; exit 2 ;;
esac
for path in "${paths[@]}"; do
  # Remove an output symlink itself, never follow it into borrowed state.
  rm -rf -- "${repo_root}/${path}"
done
