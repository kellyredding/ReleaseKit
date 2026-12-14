#include <stdio.h>
#include <string.h>

#include "../version.h"

int main(int argc, char **argv) {
    if (argc > 1 && strcmp(argv[1], "--version") == 0) {
        printf("Sample Viewer %s\n", SAMPLE_TOOL_VERSION);
        return 0;
    }
    printf("Sample Viewer: the bundle in ReleaseKit's stand-in app\n");
    return 0;
}
