/* Test-only default for every Debug test application, including exec children.
 */
#define _GNU_SOURCE
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>

static void pid0_test_stack_init(void) __attribute__((constructor));
static void pid0_test_stack_init(void) {
  pthread_attr_t attr;
  int result = pthread_attr_init(&attr);
  if (result == 0) {
    result = pthread_attr_setstacksize(&attr, 128U * 1024U);
    if (result == 0) {
      result = pthread_setattr_default_np(&attr);
    }
    pthread_attr_destroy(&attr);
  }
  if (result != 0) {
    fprintf(stderr, "pid0 test: cannot set default worker stack: %d\n", result);
    abort();
  }
}
