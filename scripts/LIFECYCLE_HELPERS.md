The following helpers are exact copies from the installed
`pkt-systems-cmake-lifecycle` skill:

- require-host-bash.sh
- cpkt-archive-cache.sh
- cpkt-toolchains.sh
- cpkt-aflpp.sh
- cpkt-afl-runtime.sh

Update them together from the installed skill. Linux builds use Bootlin
stable-2026.08-1 and AFL++ 5.02c. Check the prepared tools with normal discovery
and configuration. Native tests, installed SDK consumers, and the parser fuzz
smoke establish runtime and instrumentation coverage.

CMake resolves the helper directory from the checkout and passes it to
compiler probes as `CPKT_LIFECYCLE_SCRIPTS_DIR`. Provisioning, configuration,
and the AFL++ smoke use this same vendored helper set.
