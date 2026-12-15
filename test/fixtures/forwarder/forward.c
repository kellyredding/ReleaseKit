// A compiled app's update, forwarding to releasekit-update beside it as
// RULES.md's rule 13 says, its missing-helper line copied verbatim from the
// README. test/forwarder-spec builds it and holds it to test/forwarder.
#include <limits.h>
#include <libgen.h>
#include <mach-o/dyld.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

static int forward_update(char **words) {
    char self[PATH_MAX], real[PATH_MAX], helper[PATH_MAX];
    uint32_t size = sizeof(self);
    pid_t pid;
    int status;
    if (_NSGetExecutablePath(self, &size) != 0 || realpath(self, real) == NULL) return 1;
    char *folder = dirname(real);
    snprintf(helper, sizeof(helper), "%s/releasekit-update", folder);
    if (access(helper, X_OK) != 0) {
        fprintf(stderr, "Error: there's no releasekit-update in %s, so this copy of %s can't update itself; run the installed copy's update, or install %s again.\n",
                folder, "Example Tool", "Example Tool");
        return 1;
    }
    words[0] = helper;
    if (posix_spawn(&pid, helper, NULL, NULL, words, environ) != 0) return 1;
    while (waitpid(pid, &status, 0) < 0) {}
    return WIFSIGNALED(status) ? 128 + WTERMSIG(status) : WEXITSTATUS(status);
}

int main(int argc, char **argv) {
    if (argc > 1 && strcmp(argv[1], "--version") == 0) {
        printf("forward 0.0.1\n");
        return 0;
    }
    if (argc > 1 && strcmp(argv[1], "update") == 0) return forward_update(&argv[1]);
    printf("forward: a stand-in app whose update forwards\n");
    return 0;
}
