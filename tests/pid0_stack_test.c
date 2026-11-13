#define _GNU_SOURCE
#include "pid0/pid0.h"
#include <assert.h>
#include <pthread.h>
#include <signal.h>
#include <stddef.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

static int submain(int argc, char **argv) {
  (void)argc;
  (void)argv;
  return 42;
}

static void *check_worker(void *expected) {
  pthread_attr_t attr;
  void *address;
  size_t size;
  size_t guard;
  pid_t child;
  int status;
  struct rlimit no_core = {0, 0};
  assert(pthread_getattr_np(pthread_self(), &attr) == 0);
  assert(pthread_attr_getstack(&attr, &address, &size) == 0);
  assert(pthread_attr_getguardsize(&attr, &guard) == 0);
  assert(size == *(size_t *)expected);
  assert(guard > 0);
  assert(pthread_attr_destroy(&attr) == 0);
  assert(pid0_run(submain, 0, NULL) == 42);
  child = fork();
  assert(child >= 0);
  if (child == 0) {
    setrlimit(RLIMIT_CORE, &no_core);
    /* Let the deliberate guard fault reach waitpid even under ASan. */
    signal(SIGSEGV, SIG_DFL);
    *(volatile char *)((char *)address - 1) = 1;
    _exit(1);
  }
  assert(waitpid(child, &status, 0) == child);
  assert(WIFSIGNALED(status) && WTERMSIG(status) == SIGSEGV);
  return NULL;
}

static void *nested_worker(void *expected) {
  pthread_t nested;
  check_worker(expected);
  assert(pthread_create(&nested, NULL, check_worker, expected) == 0);
  assert(pthread_join(nested, NULL) == 0);
  return NULL;
}

int main(void) {
  pthread_t worker;
  pthread_attr_t attr;
  size_t size;
  size_t explicit_size = 1024U * 1024U;
  size_t default_size = 128U * 1024U;
  assert(pthread_getattr_default_np(&attr) == 0);
  assert(pthread_attr_getstacksize(&attr, &size) == 0);
  assert(size == default_size);
  assert(pthread_attr_setstacksize(&attr, explicit_size) == 0);
  /* Seed a larger cached allocation before checking subsequent defaults. */
  assert(pthread_create(&worker, &attr, check_worker, &explicit_size) == 0);
  assert(pthread_join(worker, NULL) == 0);
  assert(pthread_attr_destroy(&attr) == 0);
  assert(pthread_create(&worker, NULL, nested_worker, &default_size) == 0);
  assert(pthread_join(worker, NULL) == 0);
  return 0;
}
