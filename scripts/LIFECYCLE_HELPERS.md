The following helpers and their resolver fixtures are vendored unchanged from
`pkt-systems-cmake-lifecycle` in the activated Codex skill collection:

- require-host-bash.sh
- cpkt-archive-cache.sh
- cpkt-toolchains.sh
- cpkt-aflpp.sh
- cpkt-afl-runtime.sh
- test-cpkt-toolchain-resolvers.sh
- test-cpkt-aflpp-resolver.sh

Update them together from the authoritative skill. Linux Bootlin pins remain
stable-2026.08-1; AFL++ remains 5.02c. Resolver fixtures use local synthetic
inputs. Real collection/runtime and instrumentation proof belongs to the
project's native tests, package consumers and fuzz smoke check.
