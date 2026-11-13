#include <cmocka.h>

#include <errno.h>
#include <stddef.h>
#include <sys/wait.h>
#include <unistd.h>

static int run_process(char *const argv[]) {
  int status = 0;
  pid_t pid = fork();

  if (pid < 0) {
    return -1;
  }
  if (pid == 0) {
    execv(argv[0], argv);
    _exit(127);
  }
  while (waitpid(pid, &status, 0) < 0) {
    if (errno != EINTR) {
      return -1;
    }
  }
  return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

static void test_direct_mode_returns_submain_exit_code(void **state) {
  char *const argv[] = {PID0_TEST_HELPER_PATH, "direct-exit", "42", NULL};
  (void)state;
  assert_int_equal(run_process(argv), 42);
}

static void test_tty_foreground_handoff(void **state) {
  char *const argv[] = {PID0_TEST_HELPER_PATH, "tty-foreground", NULL};
  (void)state;
  assert_int_equal(run_process(argv), 0);
}

static void test_pid1_entrypoint_requires_pid1(void **state) {
  char *const argv[] = {PID0_TEST_HELPER_PATH, "pid1-exit", "24", NULL};
  (void)state;
  assert_int_equal(run_process(argv), 96);
}

int main(void) {
  const struct CMUnitTest tests[] = {
      cmocka_unit_test(test_direct_mode_returns_submain_exit_code),
      cmocka_unit_test(test_tty_foreground_handoff),
      cmocka_unit_test(test_pid1_entrypoint_requires_pid1),
  };
  return cmocka_run_group_tests(tests, NULL, NULL);
}
