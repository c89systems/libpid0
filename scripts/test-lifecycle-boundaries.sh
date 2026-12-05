#!/usr/bin/env bash
set -euo pipefail
root=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
mkdir -p "$root/build"
work=$(mktemp -d "$root/build/lifecycle-boundaries.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
fail() { printf 'lifecycle boundaries: %s\n' "$*" >&2; exit 1; }

# Cleanup removes hidden entries and output symlinks without following them.
fixture="$work/clean"
mkdir -p "$fixture/scripts" "$work/borrowed"
cp "$root/scripts/clean.sh" "$fixture/scripts/"
printf 'preserve\n' > "$work/borrowed/keep"
for output in build dist .cache; do
  mkdir -p "$fixture/$output/.hidden"
  : > "$fixture/$output/.hidden/file"
done
(cd /; "$fixture/scripts/clean.sh")
for output in build dist .cache; do [[ ! -e "$fixture/$output" ]] || fail "clean left $output"; done
ln -s "$work/borrowed" "$fixture/build"
"$fixture/scripts/clean.sh"
[[ -f "$work/borrowed/keep" && ! -L "$fixture/build" ]] || fail 'clean followed borrowed output'

# Default helper paths belong to the checkout, independent of the caller's cwd.
cp "$root/scripts/"{run-example,dist-tree}.sh "$fixture/scripts/"
mkdir -p "$fixture/build/debug/example" "$fixture/dist"
cat > "$fixture/build/debug/example/pid0-example" <<'EXAMPLE'
#!/usr/bin/env bash
printf '%s\n' "$#" "$@"
exit 23
EXAMPLE
chmod +x "$fixture/build/debug/example/pid0-example"
if output=$(cd /; "$fixture/scripts/run-example.sh"); then fail 'example lost its exit status';
else [[ $? == 23 ]] || fail 'default example did not resolve its checkout'; fi
[[ "$output" == 0 ]] || fail 'default example received unexpected arguments'
if output=$(cd /; "$fixture/scripts/run-example.sh" "$fixture/build/debug" 'Ada Lovelace'); then fail 'example lost its exit status';
else [[ $? == 23 ]] || fail 'selected example failed'; fi
[[ "$output" == $'1\nAda Lovelace' ]] || fail 'example split an argument'
: > "$fixture/dist/marker"
output=$(cd /; "$fixture/scripts/dist-tree.sh")
[[ "$output" == *marker ]] || fail 'default dist tree did not resolve its checkout'

# Required container coverage must reject missing Podman and rootful execution.
source "$root/scripts/lib/container-runtime.sh"
if PATH="$work/no-tools" pid0_prepare_podman "$fixture" > "$work/podman.log" 2>&1; then
  fail 'container gate accepted missing Podman'
fi
grep -F 'rootless Podman is required' "$work/podman.log" >/dev/null || fail 'missing Podman diagnostic'
mkdir -p "$work/tools"
printf '#!/bin/bash\nprintf "false\\n"\n' > "$work/tools/podman"
chmod +x "$work/tools/podman"
if PATH="$work/tools:$PATH" pid0_prepare_podman "$fixture" > "$work/podman.log" 2>&1; then
  fail 'container gate accepted rootful Podman'
fi
grep -F 'must run rootlessly' "$work/podman.log" >/dev/null || fail 'rootful Podman diagnostic'

# Saved crashes/hangs must fail even when the fuzzer itself exits successfully.
cp "$root/scripts/fuzz-smoke.sh" "$fixture/scripts/"
cat > "$fixture/scripts/cpkt-aflpp.sh" <<'RESOLVER'
#!/usr/bin/env bash
printf 'afl_fuzz=%s/fake-fuzzer\n' "$(dirname -- "$0")"
RESOLVER
cat > "$fixture/scripts/fake-fuzzer" <<'FUZZER'
#!/usr/bin/env bash
set -euo pipefail
while (($#)); do
  if [[ "$1" == -o ]]; then output=$2; break; fi
  shift
done
mkdir -p "$output/default/crashes" "$output/default/hangs"
if [[ -n "${PID0_FAKE_FINDING:-}" ]]; then
  : > "$output/default/$PID0_FAKE_FINDING/id:000000,sig:11,src:000000"
fi
FUZZER
chmod +x "$fixture/scripts/"{cpkt-aflpp.sh,fake-fuzzer}
"$fixture/scripts/fuzz-smoke.sh"
for finding in crashes hangs; do
  if PID0_FAKE_FINDING=$finding "$fixture/scripts/fuzz-smoke.sh" > "$work/fuzz.log" 2>&1; then
    fail "fuzz gate accepted saved $finding"
  fi
  grep -F 'saved crash or hang' "$work/fuzz.log" >/dev/null || fail 'incorrect fuzz failure diagnostic'
done
if "$fixture/scripts/fuzz-smoke.sh" crash-check > "$work/fuzz.log" 2>&1; then
  fail 'AFL crash probe passed without detecting a crash'
fi
PID0_FAKE_FINDING=crashes "$fixture/scripts/fuzz-smoke.sh" crash-check
if PID0_FAKE_FINDING=hangs "$fixture/scripts/fuzz-smoke.sh" crash-check > "$work/fuzz.log" 2>&1; then
  fail 'AFL crash probe accepted a hang in place of a crash'
fi

# Exercise the actual archive helper across changed mtimes and umasks.
source "$root/scripts/lib/archive.sh"
mkdir -p "$work/stage/payload/sub"
printf 'content\n' > "$work/stage/payload/sub/file"
printf '#!/bin/sh\nexit 0\n' > "$work/stage/payload/run"
chmod 755 "$work/stage/payload/run"
ln -s sub/file "$work/stage/payload/link"
(umask 022; pid0_archive "$work/stage" payload "$work/one.tar.gz")
touch -t 202001010000 "$work/stage/payload/sub/file"
chmod 600 "$work/stage/payload/sub/file"
(umask 077; pid0_archive "$work/stage" payload "$work/two.tar.gz")
cmp "$work/one.tar.gz" "$work/two.tar.gz" || fail 'archive bytes depend on mtime or umask'
mkdir "$work/extract"
tar -xzf "$work/two.tar.gz" -C "$work/extract"
[[ -x "$work/extract/payload/run" && -L "$work/extract/payload/link" ]] || fail 'archive lost modes or links'

# A warm SDK configuration must reject header outputs redirected into a shipment.
sdk_build="$work/redirected-sdk"
cmake --preset x86_64-linux-gnu-release -S "$root" -B "$sdk_build" \
  -DPID0_VERSION_OVERRIDE=1.2.3 > "$work/header-output.log" 2>&1 ||
  { cat "$work/header-output.log" >&2; fail 'owned single-header configuration failed'; }
mkdir -p "$sdk_build/generated" "$work/shipment"
printf 'original release header\n' > "$work/shipment/libpid0-1.2.3.h.gz"
reject_borrowed_output() {
  if cmake --preset x86_64-linux-gnu-release -S "$root" -B "$sdk_build" \
      -DPID0_VERSION_OVERRIDE=1.2.3 > "$work/header-output.log" 2>&1; then
    fail "configure accepted a borrowed $1"
  fi
  grep -F 'refusing borrowed generated output' "$work/header-output.log" >/dev/null ||
    { cat "$work/header-output.log" >&2; fail "borrowed $1 diagnostic"; }
}
ln -s "$work/shipment" "$sdk_build/generated/dist"
reject_borrowed_output 'single-header directory'
unlink "$sdk_build/generated/dist"
mkdir "$sdk_build/generated/dist"
ln -s "$work/shipment/libpid0-1.2.3.h.gz" "$sdk_build/generated/dist/libpid0-1.2.3.h.gz"
reject_borrowed_output 'single-header file'
[[ "$(cat "$work/shipment/libpid0-1.2.3.h.gz")" == 'original release header' ]] ||
  fail 'configure changed a borrowed single-header artifact'

# Configure must diagnose a missing collection without preparing or downloading.
if CPKT_TOOLCHAIN_CACHE="$work/missing-cache" cmake --preset debug -S "$root" -B "$work/missing-build" \
    -DPID0_BUILD_TESTS=OFF -DPID0_BUILD_EXAMPLES=OFF > "$work/configure.log" 2>&1; then
  fail 'configure accepted an absent collection'
fi
grep -F 'prepare with:' "$work/configure.log" >/dev/null || fail 'missing toolchain lacks preparation instruction'
[[ ! -e "$work/missing-cache" ]] || fail 'configure provisioned toolchains'

# Isolated Git fixture; signing trust and hooks never touch the developer account.
fixture="$work/release"
mkdir -p "$fixture/scripts" "$fixture/build" "$fixture/dist" "$fixture/.cache"
cp "$root/scripts/"{release,release_version}.sh "$fixture/scripts/"
printf 'clean lifecycle-checks:\n\t@printf "%%s\\n" "$@" >> producer-started\n' > "$fixture/Makefile"
cat > "$fixture/scripts/package.sh" <<'PACKAGE'
#!/usr/bin/env bash
printf 'package %s\n' "$*" >> producer-started
PACKAGE
chmod +x "$fixture/scripts/package.sh"
printf 'build/\ndist/\n.cache/\n' > "$fixture/.gitignore"
env -u GIT_DIR -u GIT_WORK_TREE git -C "$fixture" init -q -b trunk
git -C "$fixture" config core.hooksPath /dev/null
git -C "$fixture" config user.name 'Lifecycle fixture'
git -C "$fixture" config user.email 'fixture@example.invalid'
git -C "$fixture" config commit.gpgsign false
git -C "$fixture" add .
git -C "$fixture" commit -qm 'test(lifecycle): create release fixture'
git -C "$fixture" update-ref refs/remotes/origin/trunk HEAD
git -C "$fixture" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk
: > "$fixture/build/keep"
: > "$fixture/dist/keep"
: > "$fixture/.cache/keep"
reject() {
  local expected=$1
  if env -u PID0_VERSION_OVERRIDE "$fixture/scripts/release.sh" > "$work/release.log" 2>&1; then fail "release accepted $expected"; fi
  grep -F "$expected" "$work/release.log" >/dev/null || { cat "$work/release.log" >&2; fail "wrong rejection for $expected"; }
  [[ -f "$fixture/build/keep" && -f "$fixture/dist/keep" && -f "$fixture/.cache/keep" && ! -e "$fixture/producer-started" ]] || fail 'invalid release ran producers or cleaned'
}
reject 'verified signature'
git -C "$fixture" switch -qc fix/fixture
reject 'requires default branch'
git -C "$fixture" switch -q trunk
git -C "$fixture" checkout -q --detach
reject 'attached default branch'
git -C "$fixture" switch -q trunk
: > "$fixture/dirty"
reject 'clean committed worktree'
rm "$fixture/dirty"
if PID0_VERSION_OVERRIDE=1.2.3 "$fixture/scripts/release.sh" --check > "$work/release.log" 2>&1; then fail 'release accepted override'; fi
grep -F 'overrides are forbidden' "$work/release.log" >/dev/null || fail 'override diagnostic'

command -v ssh-keygen >/dev/null || fail 'ssh-keygen is required for the signed release fixture'
ssh-keygen -q -t ed25519 -N '' -f "$work/key"
printf 'fixture@example.invalid %s\n' "$(cat "$work/key.pub")" > "$work/allowed-signers"
git -C "$fixture" config gpg.format ssh
git -C "$fixture" config gpg.ssh.allowedSignersFile "$work/allowed-signers"
git -C "$fixture" config user.signingkey "$work/key"
git -C "$fixture" -c commit.gpgsign=true commit --amend --no-edit -q
reject 'exact lightweight'
git -C "$fixture" -c tag.gpgsign=false tag v0.0.0
env -u PID0_VERSION_OVERRIDE "$fixture/scripts/release.sh" --check > "$work/release.log" 2>&1 || fail 'exact v0.0.0 release rejected'
git -C "$fixture" tag -d v0.0.0 >/dev/null
git -C "$fixture" symbolic-ref refs/tags/v0.0.0 refs/heads/trunk
reject 'exact lightweight'
git -C "$fixture" symbolic-ref --delete refs/tags/v0.0.0
git -C "$fixture" -c tag.gpgsign=false tag -a v1.2.3 -m fixture
reject 'exact lightweight'
git -C "$fixture" tag -d v1.2.3 >/dev/null
git -C "$fixture" -c tag.gpgsign=false tag v1.2.3
env -u PID0_VERSION_OVERRIDE "$fixture/scripts/release.sh" --check > "$work/release.log" 2>&1 || { cat "$work/release.log"; fail 'signed tagged default-branch fixture rejected'; }
git -C "$fixture" -c tag.gpgsign=false tag v1.2.4
reject 'multiple exact'
git -C "$fixture" tag -d v1.2.4 >/dev/null
mv "$fixture/.git/index" "$work/index"
printf 'invalid Git index\n' > "$fixture/.git/index"
reject 'cannot inspect the worktree'
mv "$work/index" "$fixture/.git/index"
env -u PID0_VERSION_OVERRIDE "$fixture/scripts/release.sh" > "$work/release.log" 2>&1 ||
  { cat "$work/release.log"; fail 'valid release did not run its producers'; }
[[ "$(cat "$fixture/producer-started")" == $'clean\nlifecycle-checks\npackage all --source-smoke' ]] ||
  fail 'release did not clean once before checking and packaging the complete set'
printf 'lifecycle boundaries: cleanup, fuzz results, archives, configure and signed release gates passed\n'
