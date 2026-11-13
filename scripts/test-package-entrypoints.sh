#!/usr/bin/env bash
set -euo pipefail
root=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
mkdir -p "$root/build"
work=$(mktemp -d "$root/build/package-entrypoints.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
fail() { printf 'package entrypoints: %s\n' "$*" >&2; exit 1; }
fixture="$work/checkout with spaces"
mkdir -p "$fixture/scripts/lib" "$fixture/cmake" "$work/bin"
cp "$root/Makefile" "$fixture/"
cp "$root/scripts/"{package,configure,release_version}.sh "$fixture/scripts/"
cp "$root/scripts/lib/archive.sh" "$fixture/scripts/lib/"
cp "$root/cmake/package_checksums.cmake" "$fixture/cmake/"
cat > "$fixture/scripts/cpkt-toolchains.sh" <<'TOOLS'
#!/usr/bin/env bash
exit 0
TOOLS
cat > "$fixture/scripts/package-verify.sh" <<'VERIFY'
#!/usr/bin/env bash
printf 'verify\n' >> "$PID0_TEST_LOG"
VERIFY
chmod +x "$fixture/scripts/"{cpkt-toolchains,package-verify}.sh
(cd "$fixture"; find . -type f -printf '%P\n' | LC_ALL=C sort) > "$fixture/RELEASE_MANIFEST"
export PID0_TEST_REAL_CMAKE
PID0_TEST_REAL_CMAKE=$(command -v cmake)
export PID0_TEST_LOG="$work/operations"
cat > "$work/bin/cmake" <<'CMAKE'
#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  --preset)
    preset=$2
    cache="build/$preset/CMakeCache.txt"
    override=$(sed -n 's/^PID0_VERSION_OVERRIDE:STRING=//p' "$cache" 2>/dev/null || true)
    for arg in "$@"; do
      case "$arg" in -DPID0_VERSION_OVERRIDE=*) override=${arg#*=} ;; esac
    done
    version=${override:-${PID0_VERSION_OVERRIDE:-0.0.0}}
    target=${preset%-release}
    [[ "$preset" != release ]] || target=x86_64-linux-gnu
    mkdir -p "build/$preset/generated/dist"
    printf 'CMAKE_PROJECT_VERSION:STATIC=%s\nPID0_TARGET_ID:STRING=%s\nPID0_VERSION_OVERRIDE:STRING=%s\n' "$version" "$target" "$override" > "$cache"
    printf 'configure %s\n' "$preset" >> "$PID0_TEST_LOG" ;;
  --build)
    preset=$3
    version=$(sed -n 's/^CMAKE_PROJECT_VERSION:STATIC=//p' "build/$preset/CMakeCache.txt")
    if [[ "$*" == *package-single-header* ]]; then
      printf 'Version: %s\n' "$version" | gzip -n > "build/$preset/generated/dist/libpid0-$version.h.gz"
    fi ;;
  --install)
    mkdir -p "$4/share"
    printf 'SDK fixture\n' > "$4/share/payload" ;;
  *) exec "$PID0_TEST_REAL_CMAKE" "$@" ;;
esac
CMAKE
chmod +x "$work/bin/cmake"
export PATH="$work/bin:$PATH"
for variant in musl gnu all source; do
  rm -rf -- "$fixture/build" "$fixture/dist"
  : > "$PID0_TEST_LOG"
  PID0_VERSION_OVERRIDE=1.2.3 "$fixture/scripts/package.sh" "$variant" > "$work/package.log" 2>&1 || { cat "$work/package.log" >&2; fail "$variant failed"; }
  grep -Fx verify "$PID0_TEST_LOG" >/dev/null || fail "$variant skipped verification"
  for arch in x86_64 aarch64 armhf; do
    for libc in musl gnu; do
      artifact="$fixture/dist/libpid0-1.2.3-$arch-linux-$libc.tar.gz"
      if [[ "$variant" == all || "$variant" == "$libc" ]]; then
        [[ -f "$artifact" ]] || fail "$variant omitted $arch/$libc"
      else
        [[ ! -e "$artifact" ]] || fail "$variant built an unselected target"
      fi
    done
  done
  [[ -f "$fixture/dist/libpid0-1.2.3.tar.gz" ]] || fail 'source omitted'
done

# Candidate changes must override old cache values; copy only the selected header.
(cd "$fixture"; ./scripts/configure.sh release -DPID0_VERSION_OVERRIDE=9.9.9 > /dev/null)
printf 'stale header\n' | gzip -n > "$fixture/build/release/generated/dist/libpid0-9.9.9.h.gz"
rm -rf -- "$fixture/dist"
mkdir "$fixture/dist"
: > "$fixture/dist/keep"
PID0_VERSION_OVERRIDE=2.3.4 make --no-print-directory -s -C "$fixture" package-single-header > "$work/header.log" 2>&1 || { cat "$work/header.log" >&2; fail 'standalone header failed'; }
[[ -f "$fixture/dist/libpid0-2.3.4.h.gz" && ! -e "$fixture/dist/libpid0-9.9.9.h.gz" && -f "$fixture/dist/keep" ]] || fail 'standalone header copied stale versions or removed unrelated output'
: > "$PID0_TEST_LOG"
if "$fixture/scripts/package.sh" invalid > "$work/invalid.log" 2>&1; then fail 'invalid selection accepted'; fi
[[ ! -s "$PID0_TEST_LOG" ]] || fail 'invalid selection ran producers'
printf 'package entrypoints: subsets, candidate changes and selected header passed\n'
