// A compiled app's update with a forwarder of its own, forwarding to
// releasekit-update beside it, its two lines copied verbatim from the README,
// and the doctor's two for update --doctor, and the helper asked
// --start-check first: every check kept, but not through ReleaseKit's
// forwarder, so test/forwarder-compiled-spec holds it to failing check 1.
#include <fcntl.h>
#include <limits.h>
#include <libgen.h>
#include <mach-o/dyld.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

// Whether the system starts the helper: run once with --start-check alone,
// its input /dev/null and its errors dropped, it answers the kit's token
// alone and exits 0. A file for another architecture can start and be
// killed at once, which posix_spawn doesn't report.
static int starts(char *helper) {
    int out[2];
    if (pipe(out) != 0) return 0;
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_adddup2(&actions, out[1], 1);
    posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addclose(&actions, out[0]);
    posix_spawn_file_actions_addclose(&actions, out[1]);
    char *words[] = {helper, "--start-check", NULL};
    pid_t pid;
    int spawned = posix_spawn(&pid, helper, &actions, NULL, words, environ);
    posix_spawn_file_actions_destroy(&actions);
    close(out[1]);
    char said[64] = {0};
    size_t got = 0;
    ssize_t n;
    while (got < sizeof(said) - 1 && (n = read(out[0], said + got, sizeof(said) - 1 - got)) > 0) got += (size_t)n;
    close(out[0]);
    if (spawned != 0) return 0;
    int status;
    while (waitpid(pid, &status, 0) < 0) {}
    return WIFEXITED(status) && WEXITSTATUS(status) == 0 && strcmp(said, "releasekit-update starts\n") == 0;
}

// The line for a helper that can't be run: the doctor's when the update was
// given --doctor first, the kit's doctor through the update.
static void cant_run(const char *folder, int doctor) {
    if (doctor)
        fprintf(stderr, "Error: %s/releasekit-update is there but can't be run, so this copy of %s can't check its install; install %s again.\n",
                folder, "Example Tool", "Example Tool");
    else
        fprintf(stderr, "Error: %s/releasekit-update is there but can't be run, so this copy of %s can't update itself; install %s again.\n",
                folder, "Example Tool", "Example Tool");
}

static int forward_update(char **words) {
    char self[PATH_MAX], real[PATH_MAX], helper[PATH_MAX];
    uint32_t size = sizeof(self);
    pid_t pid;
    int status;
    struct stat there;
    int doctor = words[1] != NULL && strcmp(words[1], "--doctor") == 0;
    if (_NSGetExecutablePath(self, &size) != 0 || realpath(self, real) == NULL) return 1;
    char *folder = dirname(real);
    snprintf(helper, sizeof(helper), "%s/releasekit-update", folder);
    if (stat(helper, &there) != 0) {
        if (doctor)
            fprintf(stderr, "Error: there's no releasekit-update in %s, so this copy of %s can't check its install; run the installed copy's doctor, or install %s again.\n",
                    folder, "Example Tool", "Example Tool");
        else
            fprintf(stderr, "Error: there's no releasekit-update in %s, so this copy of %s can't update itself; run the installed copy's update, or install %s again.\n",
                    folder, "Example Tool", "Example Tool");
        return 1;
    }
    if (!starts(helper)) {
        cant_run(folder, doctor);
        return 1;
    }
    words[0] = helper;
    // Ctrl-C, or a hang-up or TERM to the process group, reaches the helper
    // and this program both: this one ignores SIGINT, SIGQUIT, SIGHUP and
    // SIGTERM while it waits, as system(3) does the first two, and the helper
    // gets their defaults back, so it ends first and its status is this one's.
    static const int waited_out[] = {SIGINT, SIGQUIT, SIGHUP, SIGTERM};
    enum { waited_count = sizeof(waited_out) / sizeof(waited_out[0]) };
    struct sigaction ignore = {0}, old[waited_count];
    ignore.sa_handler = SIG_IGN;
    posix_spawnattr_t attr;
    sigset_t defaults;
    posix_spawnattr_init(&attr);
    sigemptyset(&defaults);
    for (int i = 0; i < waited_count; i++) {
        sigaction(waited_out[i], &ignore, &old[i]);
        sigaddset(&defaults, waited_out[i]);
    }
    posix_spawnattr_setsigdefault(&attr, &defaults);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSIGDEF);
    int spawned = posix_spawn(&pid, helper, NULL, &attr, words, environ);
    posix_spawnattr_destroy(&attr);
    if (spawned == 0) {
        while (waitpid(pid, &status, 0) < 0) {}
    }
    for (int i = 0; i < waited_count; i++) sigaction(waited_out[i], &old[i], NULL);
    if (spawned != 0) {
        cant_run(folder, doctor);
        return 1;
    }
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
