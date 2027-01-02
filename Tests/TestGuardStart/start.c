#include <stdint.h>
#include "TestGuardStart.h"

// Before any test, and with no test having to ask for it: as the tests' bundle is loaded.
extern void releasekit_test_guard(void);
__attribute__((constructor)) static void start(void) { releasekit_test_guard(); }

// sandbox.h's, whose own declaration is marked deprecated.
extern int sandbox_init(const char *profile, uint64_t flags, char **errorbuf);
int releasekit_test_sandbox(const char *rules, char **why) { return sandbox_init(rules, 0, why); }
