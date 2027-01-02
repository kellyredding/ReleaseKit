#include <dlfcn.h>
#include <stddef.h>
#include "ReleaseSandbox.h"

// libsandbox's, which no header declares, so it is looked for as it is asked: a macOS without it must still
// build this. C, since Swift can't call a function that takes any number of arguments.
typedef int (*check)(pid_t pid, const char *operation, int filter, ...);

int releasekit_in_sandbox(pid_t pid, const char *denied, const char *allowed) {
  check ask = (check)dlsym(RTLD_DEFAULT, "sandbox_check");
  const int *quiet = dlsym(RTLD_DEFAULT, "SANDBOX_CHECK_NO_REPORT");
  if (ask == NULL) return 0;
  int path = 1 | (quiet == NULL ? 0 : *quiet);
  return ask(pid, "file-read-data", path, denied) == 1 && ask(pid, "file-read-data", path, allowed) == 0;
}
