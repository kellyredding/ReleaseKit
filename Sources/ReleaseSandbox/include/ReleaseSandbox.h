#include <sys/types.h>

/// Whether PID is in a sandbox whose rules shut the file DENIED and not ALLOWED, beside it: 1, or 0, which is
/// also the answer where macOS can't say or either file is gone. Two files, since an app in a sandbox of
/// macOS's own can read neither.
int releasekit_in_sandbox(pid_t pid, const char *denied, const char *allowed);
