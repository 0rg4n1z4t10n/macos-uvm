#include "use.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <sys/file.h>
#include <unistd.h>
#ifdef __APPLE__
#include <libproc.h>
#endif

static int lock_of(const char *folder, const char *name) {
    char path[PATH_MAX];
    snprintf(path, sizeof path, "%s/%s", folder, name);
    return open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
}

int use_begin(const char *folder) {
    int f = lock_of(folder, ".in-use");
    if (f < 0 || !flock(f, LOCK_SH | LOCK_NB) || errno != EWOULDBLOCK) return 0;
    printf("error: these files are being deleted\n");
    close(f);
    return -1;
}

int use_making(const char *folder) {
    int f = lock_of(folder, ".being-made");
    if (f >= 0 && flock(f, LOCK_EX | LOCK_NB) && errno == EWOULDBLOCK) {
        printf("another start is making files of this version, so this one waits\n");
        fflush(stdout);
        while (flock(f, LOCK_EX) && errno == EINTR) {}
    }
    return f;
}

void use_made(int lock) { if (lock >= 0) close(lock); }

bool use_none(const char *folder) {
    int f = lock_of(folder, ".in-use");
    return f >= 0 && !flock(f, LOCK_EX | LOCK_NB);
}

bool use_open(const char *const *files, int n) {
#ifdef __APPLE__
    pid_t p[256];
    for (int i = 0; i < n; i++) {
        int got = access(files[i], F_OK) ? 0 : proc_listpidspath(PROC_ALL_PIDS, 0, files[i], 0, p, sizeof p);
        for (int k = 0; k < got / (int)sizeof *p; k++) if (p[k] && p[k] != getpid()) return true;
    }
#else
    (void)files, (void)n;
#endif
    return false;
}
