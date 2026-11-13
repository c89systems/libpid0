# libpid0

`libpid0` is a tiny Linux PID 1 helper for C programs that need to run as init
inside a `FROM scratch` container or as PID 1 on a bare VM.

If the current process is not PID 1, `pid0_run()` just calls your submain with
`argc`/`argv` and returns its exit code.

If the current process is PID 1, `pid0_run()`:

- forks a managed child process
- puts the child in its own process group
- forwards incoming signals to that child process group
- reaps adopted child processes
- sets the child's process group as the foreground group for `stdin`,
  `stdout`, and `stderr` when those file descriptors are TTYs
- exits with the managed child's exit status

## Public ABI

```c
#include <pid0/pid0.h>

static int submain(int argc, char **argv) {
  (void)argc;
  (void)argv;
  return 0;
}

int main(int argc, char **argv) {
  return pid0_run(submain, argc, argv);
}
```

## Configuration

`PID0_STOP_TIMEOUT` controls how long PID 1 waits after the first terminate-like
signal (`SIGTERM`, `SIGINT`, `SIGQUIT`, `SIGHUP`) before sending `SIGKILL` to
the child's process group.

Accepted formats:

- `30`
- `30s`
- `1m15s`
- `2h`

The default is `30s`.

## Build

```sh
./scripts/configure.sh debug
./scripts/build.sh debug
./scripts/test.sh debug
```

The same development workflow is also available through `make`:

```sh
make build
make test
make prerelease
```

Host prerequisites are Bash >=4.4, CMake >=3.28, Ninja, Make, Git, GNU tar, coreutils,
gzip, curl or wget, a SHA-256 tool, and clang-format. The full local gate also
needs clangd, Valgrind, pkg-config, rootless Podman with Kube support, Python 3
and OpenSSL (only for the HTTPS fixture), and ssh-keygen (only for isolated
signing fixtures). Linux builds run on x86_64 Linux;
foreign architectures receive compile/link/package proof, with execution deferred.
`JOBS=2` controls the build job limit. Commands and tests run serially.

`configure.sh` explicitly prepares tools before calling CMake. Direct
`cmake --preset debug` and CMake compiler probes only discover prepared tools;
use `make deps-debug` first on a cold machine. AFL++ preparation similarly
belongs to `configure.sh fuzz`, never to configure-time discovery.
The wrapper applies the current `PID0_VERSION_OVERRIDE` environment value on each
configure and clears an older cached candidate when that value is unset. A
nonempty explicit `-DPID0_VERSION_OVERRIDE=X.Y.Z` takes precedence over the
environment value for that invocation.

Useful presets:

- `debug`
- `release`
- `asan`
- `static-release`
- `x86_64-linux-gnu-release`
- `x86_64-linux-musl-release`
- `aarch64-linux-gnu-release`
- `aarch64-linux-musl-release`
- `armhf-linux-gnu-release`
- `armhf-linux-musl-release`

Every Linux preset uses its matching checksum-pinned Bootlin GCC collection
(currently Bootlin stable-2026.08-1).
The lifecycle resolver caches complete compiler, linker, binutils, libc, and
headers under `${CPKT_TOOLCHAIN_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/cpkt/toolchains}`;
it never falls back to a host or distro compiler. `debug` and `release` use the
native `x86_64-linux-gnu` collection; Valgrind reuses the Debug binaries.

Every non-shipped Linux executable built for local development—including
examples, tests, fuzzers, and instrumentation builds—uses that collection's
ELF interpreter and private runtime search path, including its dynamic compiler
and sanitizer runtimes. They run directly; no runtime
wrapper or environment-wide library-path override is needed. Release SDK
artifacts intentionally keep normal relocatable loader metadata and are
verified to reject collection-cache paths.

`static-release` is the preset used for the scratch-container example.

## Developer Tools

Format all tracked C/header sources with:

```sh
make format
```

Validate editor diagnostics with the native debug compilation database:

```sh
make clangd
```

`clangd` is a host editor tool. It reads only `build/debug`; cross-target,
package, and release flows do not invoke it or use it to model a target ABI.
Run `make build` once after a clean checkout to prepare dependencies, generated
headers and `build/debug/compile_commands.json`. `make clangd` checks source
files and the public header through ordinary `.clangd` discovery. For a normal
change, use:

```sh
make format-check test test-lifecycle clangd
```

Inspect `dist/` as a tree while traversing `.tar.gz` artifacts virtually,
without extracting them:

```sh
./scripts/dist-tree.sh
```

## Example

The example app lives in `example/` and prints `Hello <name>!` and exits.

- default name: `World`
- positional argument: use it as the name
- `-i`: prompt on standard input for the name

Run it from the build tree:

```sh
./scripts/run-example.sh build/debug
./scripts/run-example.sh build/debug Alice
printf 'Alice\n' | ./scripts/run-example.sh build/debug -i
```

A single-header example is also built when examples are enabled:

```sh
cmake --build --preset debug --target pid0-single-header-example
build/debug/example/pid0-single-header-example Alice
```

The example scripts build a static `musl` binary through the normal CMake graph
and copy it into the `scratch` image declared in `example/Containerfile`.
No base-image download or container-side compiler bootstrap is needed.

Container workflows use rootless Podman with checkout-local storage under
`build/podman/`:

```sh
./scripts/container-build.sh
./scripts/container-run.sh Alice
./scripts/container-smoke-test.sh
```

`container-run.sh` automatically adds `-i` and `-t` when you launch it from an
interactive terminal, so `./scripts/container-run.sh -i` behaves like running
the selected runtime manually with `run -ti --rm`.

## Tests

`make test` runs required native CTest cases; `make test-lifecycle` runs isolated
cache, resolver, archive, cleanup, version and release-boundary fixtures through
CTest. `make test-all` adds native Release, ASan/UBSan, Valgrind and AFL++ smoke.
CTest rejects empty selections, stops at failure and uses bounded timeouts.
PID1 integration tests are mandatory rootless Podman Kube tests. The tracked
`tests/pid0-podman.yaml.in` template launches the actual helper as container PID1,
with an immutable locally built scratch image ID, read-only build/toolchain/host
tool mounts, no network, and a writable readiness/log directory under `build/`.
They prove child exit propagation, SIGTERM forwarding, and forced shutdown after
the stop timeout. Readiness uses a bounded FIFO handshake; teardown uses the same
rendered manifest. Missing Podman and container failures fail the gate.
The standalone example-container smoke command remains an additional explicit check.
UBSan diagnostics terminate the process; the sanitizer suite verifies this with
an intentional overflow probe. Valgrind follows exec children in integration tests
and runs separately from the sanitizer configuration.
AFL++ targets disable their own core dumps with `PR_SET_DUMPABLE` before deferred
forkserver initialization and verify the setting in each child. This prevents
delivery to host handlers such as Apport without modifying host sysctls. The
generic `core_pattern` preflight is explicitly overridden for these targets;
a mandatory CTest fixture first requires AFL++ to save an intentional SIGSEGV
with zero hangs. Parser smoke then fails on any saved crash or hang. This uses
the same pinned GCC-plugin runtime for both probes and the parser target.

Debug glibc test applications, including exec children, set default worker stacks
to 128 KiB with pthread-owned guards. CTest disables glibc's stack cache. A
regression checks actual default/nested sizes, explicit larger stacks and guard
faults. Strict warnings reject VLAs and frames larger than 4 KiB in owned code.

The build produces both:

- `libpid0.so`
- `libpid0.a`

## Packaging

Packaging writes tarballs to `dist/` with explicit ABI suffixes.

Versioning rules:

- default version: `0.0.0`
- packages use `X.Y.Z` only when `HEAD` has exactly one lightweight `vX.Y.Z`
  tag; annotated and signed tags do not activate a release version
- source archives carry their release version in `VERSION`; a malformed
  `VERSION` fails configuration rather than falling back to `0.0.0`

Artifacts:

- `dist/libpid0-<version>.tar.gz`
- `dist/libpid0-<version>.h.gz`
- `dist/libpid0-<version>-x86_64-linux-musl.tar.gz`
- `dist/libpid0-<version>-x86_64-linux-gnu.tar.gz`
- `dist/libpid0-<version>-aarch64-linux-musl.tar.gz`
- `dist/libpid0-<version>-aarch64-linux-gnu.tar.gz`
- `dist/libpid0-<version>-armhf-linux-musl.tar.gz`
- `dist/libpid0-<version>-armhf-linux-gnu.tar.gz`
- `dist/libpid0-<version>-CHECKSUMS`

Build them with:

```sh
make release
```

`make package` builds an unsigned development rehearsal. `make package-source`
refreshes only the source archive and the current artifact manifest; it does not
claim the full matrix. `PID0_VERSION_OVERRIDE=X.Y.Z` explicitly selects a candidate
version during preparation and is forbidden by the final release gate.

`make release` is the local clean release gate. Before any cleanup or producer,
it requires a clean committed worktree attached to the default branch resolved
by `origin/HEAD`, a verified signature on HEAD, exactly one lightweight release
tag on HEAD, and no candidate override. It then removes generated state,
builds the release artifacts, writes `dist/libpid0-<version>-CHECKSUMS`,
verifies the checksum-listed artifacts, and smoke-tests the source archive.
`make prerelease` runs the local checks and artifact proof incrementally,
without cleaning, tagging, signing or publishing. Formatting checks never edit
release sources. Source reconstruction uses a clean native Release build.

Prepare and verify changes on one development branch. Squash the verified
change onto the local default branch, then have the maintainer amend and sign
that commit. Verify its signature and unchanged candidate tree before creating
the lightweight release tag. Keep remote refs unchanged until that exact commit
passes the clean local release gate. Publishing is a separate maintainer action;
these commands never push, create a hosted release or trigger CI.

`./scripts/package.sh` builds and verifies the full release matrix by default
from the pinned Bootlin collections:

- x86_64 musl
- x86_64 glibc
- aarch64 musl
- aarch64 glibc
- armhf musl
- armhf glibc

Darwin arm64 is not currently a release target. `libpid0` is a Linux PID 1
helper, and a Darwin artifact would need a separate product/runtime contract
plus Mach-O package verification before it could be lifecycle-valid.

You can also build subsets:

```sh
./scripts/package.sh musl
./scripts/package.sh gnu
```

After packaging, `dist/libpid0-<version>-CHECKSUMS` is generated with
`sha256sum` entries for the produced tarballs and gzipped single-header
artifact, using basenames only. The checksum manifest is the release upload
manifest.

Archives normalize timestamps, ownership, permissions and gzip metadata while
preserving executable bits and symlinks. Warm packaging preserves other artifacts;
verification rejects stale or unlisted release artifacts. Use `make clean-dist`
when deliberately discarding an older artifact set. Single-header generation has
declared CMake inputs and outputs, so unchanged builds do not regenerate it.

Each platform package contains headers, `libpid0.a`, shared libraries, CMake
package metadata, pkg-config metadata, documentation, and the license under
`share/doc/libpid0/`. `lib/libpid0.so` is a symlink to `libpid0.so.0`, and
`lib/libpid0.so.0` is a symlink to the versioned shared library.
Package verification extracts every SDK, applies the selected Bootlin runtime
metadata to its temporary CMake and pkg-config consumers, and executes those
consumers directly for native x86_64 targets. These verification-only settings
never enter the shipped SDK.

Useful lifecycle gates:

```sh
make valgrind
make package-verify
make package-source-smoke
make print-release-version
```

The test suite uses the checksum-pinned upstream `cmocka` 2.0.2 archive. It is
verified and shared under `${CPKT_DEPENDENCY_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/cpkt/deps}`;
extraction and build state remain disposable under `.cache/`.

Use one operation per mutable checkout. Keep sources and inputs stable during a
check; restored/copied inputs with preserved timestamps require explicit build
invalidation. Cancel the entire foreground job/process group. Cache overrides
must select owned paths inside this checkout's `build/` or `.cache/`, or the
declared global cpkt cache; never borrow another checkout's generated state.
`make clean` removes all of `build/`, `dist/` and local `.cache/`, including hidden
entries, and preserves the global verified cache and workstation tools.

PID1 tests create their namespaces through Podman, with no direct `unshare`
dependency, privileged containers, or host policy changes. Build output and
container state remain owned by the invoking user so normal cleanup is unprivileged.
