#ifndef PID0_FUZZ_RUNTIME_H
#define PID0_FUZZ_RUNTIME_H

#include <stdio.h>
#include <sys/prctl.h>

#ifndef __AFL_HAVE_MANUAL_CONTROL
#error "The fuzz targets require the pinned AFL++ GCC-plugin compiler"
#endif

/* AFL++'s deferred-init signature and entrypoint, expressed in strict C89. */
static const char pid0_afl_deferred[] __attribute__((used)) =
    "##SIG_AFL_DEFER_FORKSRV##";
extern void __afl_manual_init(void);

static int pid0_fuzz_initialize(void) {
  /* Suppress core delivery to host handlers before the forkserver clones us. */
  if (prctl(PR_SET_DUMPABLE, 0L, 0L, 0L, 0L) != 0) {
    perror("fuzz: disabling core dumps");
    return -1;
  }
  __afl_manual_init();
  if (prctl(PR_GET_DUMPABLE, 0L, 0L, 0L, 0L) != 0) {
    fputs("fuzz: target core dumps must remain disabled\n", stderr);
    return -1;
  }
  return 0;
}

#endif
