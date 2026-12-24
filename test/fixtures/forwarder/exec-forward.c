// A compiled app whose update and doctor are flags (--update, --doctor), each
// forwarding through ReleaseKit's update-forward.sh, its text embedded when
// it was built (RK_FORWARD_TEXT, a header test/forwarder-compiled-spec
// writes from the file): each execs /bin/bash with it, the doctor with
// --own-checks, so bash waits out a signal sent here alone, and execs back
// into this program's own checks, --doctor-own-checks STATUS, once the helper
// has ended. It traps nothing itself. It stops reading its own options at
// either flag, so every word after it, --version included, is the helper's.
// It ignores SIGPIPE as it starts, as Crystal's runtime does, so it sets it
// back to its default before it hands over to bash, as the README says.
// test/forwarder-compiled-spec builds it and holds it to test/forwarder.
#include <limits.h>
#include <mach-o/dyld.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "forward-text.h"

// The kit's line when /bin/bash itself can't be started, for the update's exec
// and the doctor's alike: scripts/update-forward-no-bash.txt's format, which
// test/update-forward-spec holds this to word for word.
static int no_bash(void) {
    fprintf(stderr, "Error: /bin/bash can't be started, so this copy of %s can't update itself or check its install.\n",
            "Example Tool");
    return 1;
}

// bash's words: -c, the text, $0, then update, or doctor --own-checks and
// this program's entry for its own checks, the app's name, this program's
// path and the words after the flag.
static char **forward_words(const char *what, char *self, int argc, char **argv, int after) {
    char **words = calloc((size_t)(argc - after) + 10, sizeof(char *));
    int n = 0;
    words[n++] = "/bin/bash";
    words[n++] = "-c";
    words[n++] = (char *)RK_FORWARD_TEXT;
    words[n++] = "releasekit-forward";
    words[n++] = (char *)what;
    if (strcmp(what, "doctor") == 0) {
        words[n++] = "--own-checks";
        words[n++] = "--doctor-own-checks";
    }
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
    // The doctor's own checks, which bash execs once the helper has ended,
    // given its status: that status when it isn't 0, else 1 had a check of
    // its own been off, else 0.
    if (argc == 3 && strcmp(argv[1], "--doctor-own-checks") == 0) {
        int helper = atoi(argv[2]);
        printf("ok   the app's own checks\n");
        return helper;
    }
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
            signal(SIGPIPE, SIG_DFL);
            execv("/bin/bash", forward_words("doctor", self, argc, argv, i + 1));
            return no_bash();
        }
    }
    printf("example-tool: a stand-in app whose --update and --doctor forward\n");
    return 0;
}
