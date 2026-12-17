// A compiled app whose update and doctor are flags (--update, --doctor), each
// forwarding through ReleaseKit's update-forward.sh, its text embedded when
// it was built (RK_FORWARD_TEXT, a header test/forwarder-compiled-spec
// writes from the file): --update execs /bin/bash with it, and --doctor runs bash as its
// child, then its own check. It stops reading its own options at either
// flag, so every word after it, --version included, is the helper's. It
// ignores SIGPIPE as it starts, as Crystal's runtime does, so it sets it back
// to its default before it hands over to bash, as the README says.
// test/forwarder-compiled-spec builds it and holds it to test/forwarder.
#include <limits.h>
#include <mach-o/dyld.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#include "forward-text.h"

extern char **environ;

// The kit's line when /bin/bash itself can't be started, copied from the
// README, for the update's exec and the doctor's spawn alike.
static int no_bash(void) {
    fprintf(stderr, "Error: /bin/bash can't be started, so this copy of %s can't update itself or check its install.\n",
            "Example Tool");
    return 1;
}

// bash's words: -c, the text, $0, then update or doctor, the app's name,
// this program's path and the words after the flag.
static char **forward_words(const char *what, char *self, int argc, char **argv, int after) {
    char **words = calloc((size_t)(argc - after) + 8, sizeof(char *));
    int n = 0;
    words[n++] = "/bin/bash";
    words[n++] = "-c";
    words[n++] = (char *)RK_FORWARD_TEXT;
    words[n++] = "releasekit-forward";
    words[n++] = (char *)what;
    words[n++] = "Example Tool";
    words[n++] = self;
    for (int i = after; i < argc; i++) words[n++] = argv[i];
    words[n] = NULL;
    return words;
}

int main(int argc, char **argv) {
    static char self[PATH_MAX];
    uint32_t size = sizeof(self);
    signal(SIGPIPE, SIG_IGN);
    if (_NSGetExecutablePath(self, &size) != 0) return 1;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--version") == 0) {
            printf("example-tool 0.0.1\n");
            return 0;
        }
        if (strcmp(argv[i], "--update") == 0) {
            signal(SIGPIPE, SIG_DFL);
            execv("/bin/bash", forward_words("update", self, argc, argv, i + 1));
            return no_bash();
        }
        if (strcmp(argv[i], "--doctor") == 0) {
            pid_t pid;
            int status = 1;
            posix_spawnattr_t attr;
            sigset_t defaults;
            posix_spawnattr_init(&attr);
            sigemptyset(&defaults);
            sigaddset(&defaults, SIGPIPE);
            posix_spawnattr_setsigdefault(&attr, &defaults);
            posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSIGDEF);
            int spawned = posix_spawn(&pid, "/bin/bash", NULL, &attr, forward_words("doctor", self, argc, argv, i + 1), environ);
            posix_spawnattr_destroy(&attr);
            if (spawned != 0) return no_bash();
            while (waitpid(pid, &status, 0) < 0) {}
            printf("the app's own checks: ok\n");
            return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
        }
    }
    printf("example-tool: a stand-in app whose --update and --doctor forward\n");
    return 0;
}
