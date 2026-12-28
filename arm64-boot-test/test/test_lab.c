/* The limits of src/lab.c on a Mac, tried from the inside. test_lab limits|open FOLDER OURS APP SERVER KEY [MOST_MB] */
#include "../src/lab.h"
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void over(const char *why) { printf("over: %s\n", why), fflush(stdout); }

int main(int argc, char **argv) {
    int port;
    setvbuf(stdout, NULL, _IOLBF, 0);
    if (argc == 4 && !strcmp(argv[1], "lab-guard")) return lab_guard(argv[2], argv[3]);
    if (argc == 3 && !strcmp(argv[1], "lab-canary")) return lab_canary();
    if (argc < 7) return 2;
    lab l = {.folder = argv[2], .ours = argv[3], .app = argv[4], .home = getenv("HOME"), .server = argv[5], .key = argv[6], .log = fopen("/tmp/lab.log", "a"),
             .most_bytes = (argc > 7 ? atoll(argv[7]) : 1000) << 20, .keep_free = atoll(getenv("LAB_KEEP") ?: "1") << 20, .most_memory = 1500ll << 20, .windows = getenv("LAB_WINDOWS") != NULL, .over = over};
    if (!strcmp(argv[1], "limits")) {
        int bad = lab_limits(&l);
        printf("%d wrong\n", bad);
        lab_close();
        return bad != 0;
    }
    if (lab_open(&l, &port) < 0) return 1;
    printf("port %d\n", port);
    while (getchar() != EOF) {}
    lab_close();
    return 0;
}
