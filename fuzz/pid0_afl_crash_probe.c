#include "pid0_fuzz_runtime.h"

#include <signal.h>
#include <unistd.h>

int main(void) {
  char input = '0';
  if (pid0_fuzz_initialize() != 0) {
    return 111;
  }
  if (read(STDIN_FILENO, &input, 1) == 1 && input != '0') {
    raise(SIGSEGV);
  }
  return 0;
}
