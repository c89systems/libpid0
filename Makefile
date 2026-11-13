SHELL := bash
.DEFAULT_GOAL := help
MAKEFLAGS += --no-builtin-rules
.NOTPARALLEL:

JOBS ?= 2
export CMAKE_BUILD_PARALLEL_LEVEL := $(JOBS)
export CTEST_PARALLEL_LEVEL := 1

.PHONY: help deps-debug deps-release deps-cross configure build build-debug build-release build-host test test-debug test-host test-lifecycle test-all asan valgrind fuzz fuzz-smoke format format-check clangd package package-single-header package-source package-source-smoke package-checksums package-verify prerelease release lifecycle-version-contract print-release-version container-example container-smoke-test clean clean-dist

help:
	@printf '%s\n' \
	  'make build / test      Build native Debug / run its required CTest suite.' \
	  'make test-host         Build and test native Release.' \
	  'make test-lifecycle    Run isolated lifecycle fixtures through CTest.' \
	  'make asan / valgrind   Run native sanitizer / memory checks.' \
	  'make fuzz-smoke        Run five seconds of native AFL++ fuzzing.' \
	  'make format[-check]    Format sources / verify formatting without edits.' \
	  'make clangd            Build Debug and check ordinary editor discovery.' \
	  'make package          Build and verify all six Linux SDKs, source and header.' \
	  'make package-source-smoke  Reconstruct and test the packaged source in Release.' \
	  'make package-verify   Verify the current checksum-listed artifact set.' \
	  'make prerelease       Run all local checks and package/source proof incrementally.' \
	  'make release          Require signed, tagged default-branch HEAD; clean and run prerelease.' \
	  'make deps-debug / deps-release / deps-cross  Prepare pinned compiler collections.' \
	  'make configure        Prepare and configure native Debug.' \
	  'make print-release-version / lifecycle-version-contract  Inspect / test version resolution.' \
	  'make container-example / container-smoke-test  Optional container workflows (ARGS="Alice").' \
	  'make clean / clean-dist  Remove all generated local state / only dist/.' \
	  'JOBS=2 controls the build job limit; commands and tests run serially.'

deps-debug deps-release:
	./scripts/cpkt-toolchains.sh ensure x86_64-linux-gnu

deps-cross:
	@for target in x86_64 aarch64 armhf; do \
	  for libc in gnu musl; do ./scripts/cpkt-toolchains.sh ensure $$target-linux-$$libc || exit; done; \
	done

configure:
	./scripts/configure.sh debug

build build-debug: configure
	./scripts/build.sh debug

build-release build-host:
	./scripts/configure.sh release
	./scripts/build.sh release

test test-debug: build
	./scripts/test.sh debug

test-host: build-release
	./scripts/test.sh release

test-lifecycle:
	cmake -S tests/lifecycle -B build/lifecycle
	ctest --test-dir build/lifecycle -L lifecycle --stop-on-failure --output-on-failure --no-tests=error

test-all: test test-lifecycle test-host asan valgrind fuzz-smoke

asan:
	./scripts/configure.sh asan
	./scripts/build.sh asan
	./scripts/test.sh asan

valgrind: build
	./scripts/valgrind.sh

fuzz:
	./scripts/configure.sh fuzz
	./scripts/build.sh fuzz

fuzz-smoke: fuzz
	ctest --test-dir build/fuzz -L fuzz --stop-on-failure --output-on-failure --no-tests=error

format format-check:
	./scripts/format.sh $@

clangd: build
	./scripts/clangd-check.sh

package:
	./scripts/package.sh

package-source:
	./scripts/package.sh source

package-single-header:
	./scripts/configure.sh release
	cmake --build --preset release --target package-single-header
	mkdir -p dist
	cp "build/release/generated/dist/libpid0-$$(./scripts/release_version.sh).h.gz" dist/

package-source-smoke:
	cmake -S tests/lifecycle -B build/lifecycle
	ctest --test-dir build/lifecycle -L source --stop-on-failure --output-on-failure --no-tests=error

package-checksums:
	cmake -DPID0_ROOT="$(CURDIR)" -DPID0_VERSION="$$(./scripts/release_version.sh)" -P cmake/package_checksums.cmake

package-verify:
	./scripts/package-verify.sh

prerelease: format-check test test-lifecycle asan valgrind fuzz-smoke clangd package package-source-smoke

release:
	./scripts/release.sh

lifecycle-version-contract:
	cmake -S tests/lifecycle -B build/lifecycle
	ctest --test-dir build/lifecycle -R '^release-version-contract$$' --stop-on-failure --output-on-failure --no-tests=error

print-release-version:
	./scripts/release_version.sh

container-example:
	./scripts/container-run.sh $(ARGS)

container-smoke-test:
	cmake -S tests/lifecycle -B build/lifecycle
	ctest --test-dir build/lifecycle -L container --output-on-failure --no-tests=error

clean:
	./scripts/clean.sh

clean-dist:
	./scripts/clean.sh dist
