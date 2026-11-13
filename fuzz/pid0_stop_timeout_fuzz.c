#include "pid0_fuzz_runtime.h"
#include "pid0_internal.h"

#include <stdlib.h>
#include <unistd.h>

int main(void) {
  char *input;
  struct timespec timeout;
  ssize_t count;

  if (pid0_fuzz_initialize() != 0) {
    return 111;
  }
  input = malloc(4097);
  if (input == NULL) {
    return 111;
  }
  count = read(STDIN_FILENO, input, 4096);

  if (count > 0) {
    input[count] = '\0';
    (void)pid0_parse_stop_timeout(input, &timeout);
  }
  free(input);
  return 0;
}
