#!/usr/bin/env bash
set -euo pipefail
root=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
mkdir -p "$root/build"
work=$(mktemp -d "$root/build/bootlin-runtime.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
fail() { printf 'Bootlin runtime fixture: %s\n' "$*" >&2; exit 1; }
collection="$work/collection with spaces"
mkdir -p "$collection/runtime" "$collection/lib"
: > "$collection/runtime/libasan.so.8"
: > "$collection/runtime/libubsan.so.1"
: > "$collection/runtime/libm.so.6"
: > "$work/application"
: > "$work/libfixture.so"
export PID0_FIXTURE_LOCAL_LIBRARY="$work/libfixture.so"
export PID0_FIXTURE_LOADER="$collection/lib/ld-linux-x86-64.so.2"
export PID0_FIXTURE_RPATH="$collection/lib:$collection/runtime"
export PID0_FIXTURE_LIBRARY_ROOT="$collection"
cat > "$work/readelf" <<'READELF'
#!/usr/bin/env bash
case "$1" in
  -l) printf '[Requesting program interpreter: %s]\n' "$PID0_FIXTURE_LOADER" ;;
  -d) printf '(RPATH) Library rpath: [%s]\n' "$PID0_FIXTURE_RPATH" ;;
  *) exit 1 ;;
esac
READELF
cat > "$PID0_FIXTURE_LOADER" <<'LOADER'
#!/usr/bin/env bash
printf 'libasan.so.8 => %s/runtime/libasan.so.8 (0x0000000000010000)\n' "$PID0_FIXTURE_LIBRARY_ROOT"
printf 'libubsan.so.1 => %s/runtime/libubsan.so.1 (0x0000000000020000)\n' "$PID0_FIXTURE_LIBRARY_ROOT"
printf 'libm.so.6 => %s/runtime/libm.so.6 (0x0000000000030000)\n' "${PID0_FIXTURE_MATH_ROOT:-$PID0_FIXTURE_LIBRARY_ROOT}"
printf 'libfixture.so => %s (0x0000000000040000)\n' "$PID0_FIXTURE_LOCAL_LIBRARY"
LOADER
chmod +x "$work/readelf" "$PID0_FIXTURE_LOADER"
probe() {
  cmake "-DPID0_READELF=$work/readelf" "-DPID0_EXPECTED_INTERPRETER=$PID0_FIXTURE_LOADER" \
    "-DPID0_EXPECTED_RPATH=$PID0_FIXTURE_RPATH" "-DPID0_EXPECTED_RUNTIME_ROOT=$1" \
    -DPID0_VERIFY_RUNTIME_RESOLUTION=ON '-DPID0_REQUIRED_RUNTIME_LIBRARIES=libasan.so|libubsan.so' \
    "-DPID0_LOCAL_LIBRARIES=$work/libfixture.so" \
    "-DPID0_EXECUTABLES=$work/application" -P "$root/tests/pid0_bootlin_runtime_test.cmake"
}
probe "$collection"
ln -s "$collection" "$work/collection-alias"
probe "$work/collection-alias"
export PID0_FIXTURE_LIBRARY_ROOT="$work/other collection"
mkdir -p "$PID0_FIXTURE_LIBRARY_ROOT/runtime"
: > "$PID0_FIXTURE_LIBRARY_ROOT/runtime/libasan.so.8"
: > "$PID0_FIXTURE_LIBRARY_ROOT/runtime/libubsan.so.1"
: > "$PID0_FIXTURE_LIBRARY_ROOT/runtime/libm.so.6"
if probe "$collection" > "$work/rejected.log" 2>&1; then fail 'accepted a runtime outside the selected collection'; fi
grep -F 'outside the selected Bootlin' "$work/rejected.log" >/dev/null || { cat "$work/rejected.log" >&2; fail 'incorrect runtime diagnostic'; }
export PID0_FIXTURE_MATH_ROOT="$PID0_FIXTURE_LIBRARY_ROOT"
export PID0_FIXTURE_LIBRARY_ROOT="$collection"
if probe "$collection" > "$work/rejected.log" 2>&1; then fail 'accepted foreign libm with pinned sanitizer libraries'; fi
grep -F 'resolves libm.so.6 outside' "$work/rejected.log" >/dev/null || fail 'indirect runtime diagnostic'
printf 'Bootlin runtime fixture: spaced paths, canonical roots and full runtime closure passed\n'
