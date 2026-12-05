#!/usr/bin/env bash
set -euo pipefail
root=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
mkdir -p "$root/build"
work=$(mktemp -d "$root/build/package-entrypoints.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
fail() { printf 'package entrypoints: %s\n' "$*" >&2; exit 1; }
fixture="$work/checkout with spaces"
mkdir -p "$fixture/scripts/lib" "$work/bin"
cp "$root/Makefile" "$fixture/"
cp "$root/scripts/"{package,configure,release_version}.sh "$fixture/scripts/"
cp "$root/scripts/lib/"{archive,package-inventory}.sh "$fixture/scripts/lib/"
cat > "$fixture/scripts/cpkt-toolchains.sh" <<'TOOLS'
#!/usr/bin/env bash
exit 0
TOOLS
cat > "$fixture/scripts/package-verify.sh" <<'VERIFY'
#!/usr/bin/env bash
printf 'verify %s\n' "$*" >> "$PID0_TEST_LOG"
VERIFY
chmod +x "$fixture/scripts/"{cpkt-toolchains,package-verify}.sh
git -C "$fixture" init -q
git -C "$fixture" add Makefile scripts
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
  *) exit 2 ;;
esac
CMAKE
chmod +x "$work/bin/cmake"
export PATH="$work/bin:$PATH"
mkdir -p "$fixture/dist"
printf 'prior release\n' > "$fixture/dist/libpid0-1.0.0-CHECKSUMS"
for variant in musl gnu source rehearsal all; do
  : > "$PID0_TEST_LOG"
  output="$fixture/build/package/$variant/1.2.3"
  if [[ "$variant" == all ]]; then
    [[ "$(ls -A "$fixture/dist")" == libpid0-1.0.0-CHECKSUMS ]] || fail 'preparation touched dist'
    if PID0_VERSION_OVERRIDE=1.2.3 "$fixture/scripts/package.sh" all > "$work/package.log" 2>&1; then
      fail 'complete packaging accepted a stale dist manifest'
    fi
    [[ ! -s "$PID0_TEST_LOG" ]] || fail 'stale dist started producers'
    rm "$fixture/dist/libpid0-1.0.0-CHECKSUMS"
    output="$fixture/dist"
  fi
  PID0_VERSION_OVERRIDE=1.2.3 "$fixture/scripts/package.sh" "$variant" > "$work/package.log" 2>&1 || { cat "$work/package.log" >&2; fail "$variant failed"; }
  grep -Fx "verify $variant" "$PID0_TEST_LOG" >/dev/null || fail "$variant skipped verification"
  manifest="$output/libpid0-1.2.3-CHECKSUMS"
  (cd "$output"; sha256sum --strict -c "${manifest##*/}") || fail "$variant left invalid checksums"
  for arch in x86_64 aarch64 armhf; do
    for libc in musl gnu; do
      artifact="$output/libpid0-1.2.3-$arch-linux-$libc.tar.gz"
      if [[ "$variant" == all || "$variant" == rehearsal || "$variant" == "$libc" ]]; then
        [[ -f "$artifact" ]] || fail "$variant omitted $arch/$libc"
        [[ "$(grep -Fxc "configure $arch-linux-$libc-release" "$PID0_TEST_LOG")" == 1 ]] ||
          fail "$variant must configure $arch/$libc once"
      else
        [[ ! -e "$artifact" ]] && ! grep -Fxq "configure $arch-linux-$libc-release" "$PID0_TEST_LOG" ||
          fail "$variant built an unselected target"
      fi
    done
  done
  case "$variant" in
    all|rehearsal)
      [[ -f "$output/libpid0-1.2.3.h.gz" && -f "$output/libpid0-1.2.3.tar.gz" ]] || fail 'incomplete package' ;;
    source)
      [[ -f "$output/libpid0-1.2.3.tar.gz" && ! -e "$output/libpid0-1.2.3.h.gz" ]] || fail 'incorrect source selection' ;;
    gnu|musl)
      [[ ! -e "$output/libpid0-1.2.3.tar.gz" && ! -e "$output/libpid0-1.2.3.h.gz" ]] || fail 'binary selection shipped source or header' ;;
  esac
  ! grep -Fxq 'configure release' "$PID0_TEST_LOG" || fail 'packaging configured an extra native build for the header'
done

# Re-run the same public binary entrypoint with different input mtimes and umask.
output="$fixture/build/package/gnu/1.2.3"
cp "$output/libpid0-1.2.3-CHECKSUMS" "$work/gnu-checksums"
touch -t 202001010000 "$fixture/Makefile"
(umask 077; PID0_VERSION_OVERRIDE=1.2.3 "$fixture/scripts/package.sh" gnu) > "$work/package.log" 2>&1 ||
  { cat "$work/package.log" >&2; fail 'repackaging failed'; }
cmp "$work/gnu-checksums" "$output/libpid0-1.2.3-CHECKSUMS" || fail 'rehearsal checksums changed'

# Candidate changes must override old cache values; copy only the selected header.
(cd "$fixture"; ./scripts/configure.sh x86_64-linux-gnu-release -DPID0_VERSION_OVERRIDE=9.9.9 > /dev/null)
printf 'stale header\n' | gzip -n > "$fixture/build/x86_64-linux-gnu-release/generated/dist/libpid0-9.9.9.h.gz"
: > "$fixture/dist/keep"
PID0_VERSION_OVERRIDE=2.3.4 make --no-print-directory -s -C "$fixture" package-single-header > "$work/header.log" 2>&1 || { cat "$work/header.log" >&2; fail 'standalone header failed'; }
output="$fixture/build/package/header/2.3.4"
[[ -f "$output/libpid0-2.3.4.h.gz" && ! -e "$output/libpid0-9.9.9.h.gz" && -f "$fixture/dist/keep" ]] || fail 'standalone header copied stale versions or removed unrelated output'
: > "$PID0_TEST_LOG"
if "$fixture/scripts/package.sh" invalid > "$work/invalid.log" 2>&1; then fail 'invalid selection accepted'; fi
if "$fixture/scripts/package.sh" musl --source-smoke > "$work/invalid.log" 2>&1; then fail 'invalid smoke scope accepted'; fi
if PID0_VERSION_OVERRIDE=00.4.2 "$fixture/scripts/package.sh" rehearsal > "$work/invalid.log" 2>&1; then
  fail 'noncanonical candidate version accepted'
fi
grep -F 'without leading zeroes' "$work/invalid.log" >/dev/null || fail 'noncanonical candidate diagnostic'
ln -s "$fixture/dist" "$fixture/build/package/gnu/9.9.9"
if PID0_VERSION_OVERRIDE=9.9.9 "$fixture/scripts/package.sh" gnu > "$work/invalid.log" 2>&1; then fail 'borrowed output accepted'; fi
[[ ! -s "$PID0_TEST_LOG" ]] || fail 'invalid selection ran producers'

for metadata in VERSION RELEASE_MANIFEST; do
  printf 'borrowed %s\n' "$metadata" > "$work/borrowed-$metadata"
  ln -s "$work/borrowed-$metadata" "$fixture/$metadata"
done
git -C "$fixture" add VERSION RELEASE_MANIFEST
PID0_VERSION_OVERRIDE=3.4.5 "$fixture/scripts/package.sh" source > "$work/source.log" 2>&1 ||
  { cat "$work/source.log" >&2; fail 'source packaging did not replace tracked release metadata'; }
source_archive="$fixture/build/package/source/3.4.5/libpid0-3.4.5.tar.gz"
[[ "$(tar -xOzf "$source_archive" libpid0-3.4.5/VERSION)" == '3.4.5' ]] || fail 'source version was not injected'
for metadata in VERSION RELEASE_MANIFEST; do
  [[ "$(cat "$work/borrowed-$metadata")" == "borrowed $metadata" ]] || fail "staging modified borrowed $metadata"
done
source_manifest="$(tar -xOzf "$source_archive" libpid0-3.4.5/RELEASE_MANIFEST)"
[[ "$(grep -Fxc VERSION <<< "$source_manifest")" == 1 &&
   "$(grep -Fxc RELEASE_MANIFEST <<< "$source_manifest")" == 1 ]] || fail 'source metadata occurs more than once'
printf 'package entrypoints: subsets, candidate changes and selected header passed\n'
