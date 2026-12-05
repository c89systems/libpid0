#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd -- "$script_dir/.." && pwd)
mkdir -p "${repo_root}/build"
tmp_root=$(mktemp -d "${repo_root}/build/package-checksums.XXXXXX")
trap 'rm -rf -- "$tmp_root"' EXIT

fail() {
  printf 'test-package-checksums.sh: %s\n' "$*" >&2
  exit 1
}

fixture="$tmp_root/inventory"
output="$fixture/build/package/source/0.4.2"
source_root="$fixture/stage/libpid0-0.4.2"
mkdir -p "$fixture/dist" "$source_root" "$fixture/scripts/lib" "$output"
cp "$repo_root/scripts/"{package-verify,release_version}.sh "$fixture/scripts/"
cp "$repo_root/scripts/lib/package-inventory.sh" "$fixture/scripts/lib/"
printf '0.4.2\n' > "$fixture/VERSION"
: > "$fixture/RELEASE_MANIFEST"
printf '0.4.2\n' > "$source_root/VERSION"
printf 'packaged license\n' > "$source_root/LICENSE"
printf 'LICENSE\nRELEASE_MANIFEST\nVERSION\n' > "$source_root/RELEASE_MANIFEST"
artifact=libpid0-0.4.2.tar.gz
manifest="$output/libpid0-0.4.2-CHECKSUMS"
pack_source() {
  tar -C "$fixture/stage" -czf "$output/$artifact" libpid0-0.4.2
  (cd "$output"; sha256sum "$artifact" > "$manifest")
}
verify() { PID0_VERSION_OVERRIDE=0.4.2 "$fixture/scripts/package-verify.sh" "${1:-source}" "${@:2}"; }
reject() {
  if verify "${3:-source}" > "$fixture/rejection.log" 2>&1; then fail "accepted $1"; fi
  grep -F "$2" "$fixture/rejection.log" >/dev/null || { cat "$fixture/rejection.log" >&2; fail "incorrect diagnostic for $1"; }
}
pack_source
verify
cp "$manifest" "$output/$artifact" "$fixture/dist/"
reject 'source-only manifest as a complete release' 'required artifact is missing' all
rm "$fixture/dist/"*
mv "$manifest" "$output/libpid0-0.4.3-CHECKSUMS"
reject 'manifest version mismatch' 'version'
mv "$output/libpid0-0.4.3-CHECKSUMS" "$manifest"
mv "$manifest" "$output/libpid0-00.4.2-CHECKSUMS"
reject 'noncanonical manifest version' 'without leading zeroes'
mv "$output/libpid0-00.4.2-CHECKSUMS" "$manifest"
: > "$output/libpid0-0.4.20.h.gz"
reject 'unlisted version sharing a prefix' 'unlisted artifact'
rm "$output/libpid0-0.4.20.h.gz"
ln -s "$artifact" "$output/libpid0-0.4.2.h"
reject 'unlisted obsolete header symlink' 'unlisted artifact'
rm "$output/libpid0-0.4.2.h"
cat "$manifest" > "$fixture/entry"
cat "$fixture/entry" >> "$manifest"
reject 'duplicate upload entry' 'duplicate'
cp "$fixture/entry" "$manifest"
printf 'malformed line\n' >> "$manifest"
reject 'malformed upload entry' 'malformed checksum'
cp "$fixture/entry" "$manifest"
mv "$output/$artifact" "$fixture/actual-artifact"
ln -s "$fixture/actual-artifact" "$output/$artifact"
reject 'checksum-listed symlink' 'missing or non-regular file'
rm "$output/$artifact"
mv "$fixture/actual-artifact" "$output/$artifact"
printf 'corrupt\n' >> "$output/$artifact"
reject 'changed payload' 'FAILED'
pack_source
verify
printf '0.4. 2\n' > "$fixture/stage/libpid0-0.4.2/VERSION"
pack_source
reject 'malformed source version' 'VERSION'
printf '0.4.2\n' > "$fixture/stage/libpid0-0.4.2/VERSION"
: > "$fixture/stage/libpid0-0.4.2/unlisted"
pack_source
reject 'incomplete source manifest' 'does not exactly match RELEASE_MANIFEST'

unlink "$source_root/unlisted"
mkdir "$source_root/sub"
: > "$fixture/borrowed"
printf 'LICENSE\nRELEASE_MANIFEST\nVERSION\nsub/link\n' > "$source_root/RELEASE_MANIFEST"
ln -s ../VERSION "$source_root/sub/link"
pack_source
verify
ln -sfn "$fixture/borrowed" "$source_root/sub/link"
pack_source
reject 'absolute source symlink' 'source symlink must be relative'
ln -sfn ../../../../../borrowed "$source_root/sub/link"
pack_source
reject 'escaping relative source symlink' 'source symlink escapes the archive'
ln -sfn ../../libpid0-0.4.2/VERSION "$source_root/sub/link"
pack_source
reject 'source symlink leaving and re-entering the archive' 'source symlink escapes the archive'
ln -sfn missing-target "$source_root/sub/link"
pack_source
reject 'dangling relative source symlink' 'cannot resolve source symlink'

unlink "$source_root/sub/link"
mkdir "$source_root/.cache"
: > "$source_root/.cache/generated"
printf '.cache/generated\nLICENSE\nRELEASE_MANIFEST\nVERSION\n' > "$source_root/RELEASE_MANIFEST"
pack_source
reject 'generated cache in source archive' 'source archive contains .cache'
unlink "$source_root/.cache/generated"
rmdir "$source_root/.cache"
printf 'gitdir: absent\n' > "$source_root/.git"
printf '.git\nLICENSE\nRELEASE_MANIFEST\nVERSION\n' > "$source_root/RELEASE_MANIFEST"
pack_source
reject 'Git worktree marker in source archive' 'source archive contains .git'

unlink "$source_root/.git"
printf 'LICENSE\nRELEASE_MANIFEST\nVERSION\n' > "$source_root/RELEASE_MANIFEST"
pack_source
cat > "$fixture/scripts/test_release_from_source.sh" <<'SMOKE'
#!/usr/bin/env bash
set -euo pipefail
mkdir -p "$1/build/release/"{CMakeFiles,Testing/Temporary}
printf 'configuration detail\n' > "$1/build/release/CMakeFiles/CMakeConfigureLog.yaml"
printf 'CTest failure detail\n' > "$1/build/release/Testing/Temporary/LastTest.log"
printf 'source failure output\n' >&2
exit 1
SMOKE
chmod +x "$fixture/scripts/test_release_from_source.sh"
if verify source --source-smoke > "$fixture/smoke-failure.log" 2>&1; then fail 'source smoke failure was ignored'; fi
diagnostics=$(sed -n 's/^.*diagnostics: //p' "$fixture/smoke-failure.log")
[[ "$diagnostics" == "$fixture/build/source-smoke-logs."* ]] || fail 'source smoke diagnostic path missing'
grep -Fxq 'source failure output' "$diagnostics/source-smoke.log" || fail 'source smoke output missing'
grep -Fxq 'configuration detail' "$diagnostics/CMakeConfigureLog.yaml" || fail 'configuration log missing'
grep -Fxq 'CTest failure detail' "$diagnostics/LastTest.log" || fail 'CTest log missing'

# Complete sets use the source archive's license even after the checkout changes.
# Stop at target discovery after the license check. Real SDKs exercise the rest.
printf 'new checkout license\n' > "$fixture/LICENSE"
sdk=libpid0-0.4.2-x86_64-linux-gnu
sdk_root="$fixture/stage/$sdk"
mkdir -p "$sdk_root/"{include/pid0,lib/cmake/pid0,lib/pkgconfig,share/doc/libpid0}
touch "$sdk_root/include/pid0/pid0.h" "$sdk_root/lib/"{libpid0.a,libpid0.so.0.4.2} \
  "$sdk_root/lib/cmake/pid0/"pid0{Config,ConfigVersion,Targets,Targets-release}.cmake \
  "$sdk_root/lib/pkgconfig/pid0.pc" "$sdk_root/share/doc/libpid0/README.md"
ln -s libpid0.so.0 "$sdk_root/lib/libpid0.so"
ln -s libpid0.so.0.4.2 "$sdk_root/lib/libpid0.so.0"
cp "$source_root/LICENSE" "$sdk_root/share/doc/libpid0/LICENSE"
cat > "$fixture/scripts/discover_target_tools.sh" <<'TOOLS'
#!/usr/bin/env bash
printf 'fixture reached target inspection\n' >&2
exit 1
TOOLS
chmod +x "$fixture/scripts/discover_target_tools.sh"
cp "$output/$artifact" "$fixture/dist/"
touch "$fixture/dist/"libpid0-0.4.2-{x86_64-linux-musl,aarch64-linux-gnu,aarch64-linux-musl,armhf-linux-gnu,armhf-linux-musl}.tar.gz \
  "$fixture/dist/libpid0-0.4.2.h.gz"
pack_sdk() {
  tar --owner=0 --group=0 -C "$fixture/stage" -czf "$fixture/dist/$sdk.tar.gz" "$sdk"
  (cd "$fixture/dist"; sha256sum -- libpid0-*.tar.gz libpid0-*.h.gz > libpid0-0.4.2-CHECKSUMS)
}
pack_sdk
reject 'synthetic binaries' 'fixture reached target inspection' all
cp "$fixture/LICENSE" "$sdk_root/share/doc/libpid0/LICENSE"
pack_sdk
reject 'SDK license different from packaged source' 'incorrect SDK license' all

printf 'test-package-checksums.sh: checksum manifest contract ok\n'
