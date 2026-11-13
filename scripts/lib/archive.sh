#!/usr/bin/env bash
# Fixed archive metadata; preserve executable bits and relative symlinks.
pid0_archive() (
  set -euo pipefail
  cd "$1"
  LC_ALL=C tar --sort=name --mtime="@${SOURCE_DATE_EPOCH:-0}" \
    --owner=0 --group=0 --numeric-owner --mode='u+rw,go+r,go-w,a+X' -cf - "$2" |
    gzip -n -9 > "$3"
)
