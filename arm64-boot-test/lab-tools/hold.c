/* hold MB SECONDS PROGRAM [ARGS]   runs a program and all that it starts under a memory and a time limit, and ends every one of them at the end.
 * Exit: the program's own, 137 over the memory, 124 over the time, 125 when it isn't started.
 * macOS has no limit on real memory for a program and its children, so this one looks 100 times a second.
 * A file end-PID in HOLD_DIR ends the one with that PID: a signal reaches only what the same session's sandbox started.
 * HOLD_DIR: a folder where the running ones write down what they may use, together at most HOLD_ALL MB. HOLD_FREE: per cent of the machine's memory that must stay free (15). */
#include <dirent.h>
#include <errno.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <libproc.h>
#include <sys/sysctl.h>
#endif

enum { MOST = 4096 };
struct one { pid_t pid; uint64_t born, bytes; };
static struct one all[MOST];
static int n;
static volatile sig_atomic_t stop;
static char mine[1200], end[1200];

static bool look(pid_t pid, struct one *o, pid_t *from) {
#ifdef __APPLE__
    struct rusage_info_v2 u;
    if (proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&u)) return false;
    if (from) from[0] = from[1] = 0;
    *o = (struct one){pid, u.ri_proc_start_abstime, u.ri_phys_footprint};
    return true;
#else
    char path[64], text[1024], state;
    unsigned long long born;
    long rss;
    int up, group;
    snprintf(path, sizeof path, "/proc/%d/stat", pid);
    FILE *f = fopen(path, "r");
    if (!f) return false;
    size_t got = fread(text, 1, sizeof text - 1, f);
    fclose(f), text[got] = 0;
    char *at = strrchr(text, ')');
    if (!at || sscanf(at + 2, "%c %d %d %*d %*d %*d %*u %*u %*u %*u %*u %*u %*u %*d %*d %*d %*d %*d %*d %llu %*u %ld", &state, &up, &group, &born, &rss) != 5 || state == 'Z') return false;
    if (from) from[0] = up, from[1] = group;
    *o = (struct one){pid, born, (uint64_t)rss * (uint64_t)sysconf(_SC_PAGESIZE)};
    return true;
#endif
}

static bool known(pid_t pid) {
    for (int i = 0; i < n; i++) if (all[i].pid == pid) return true;
    return false;
}

static void add(pid_t pid) {
    struct one o;
    if (pid > 1 && pid != getpid() && n < MOST && !known(pid) && look(pid, &o, NULL)) all[n++] = o;
}

/* Who is still there, and whom they started. One whose parent has ended stays known from the look before. */
static uint64_t count(pid_t first) {
    int kept = 0;
    uint64_t bytes = 0;
    for (int i = 0; i < n; i++) {
        struct one o;
        if (look(all[i].pid, &o, NULL) && o.born == all[i].born) all[kept++] = o;
    }
    n = kept;
#ifdef __APPLE__
    pid_t p[MOST];
    int m = proc_listpgrppids(first, p, sizeof p);
    for (int i = 0; i < m && i < MOST; i++) add(p[i]);
    for (int i = 0; i < n; i++) {
        m = proc_listchildpids(all[i].pid, p, sizeof p);
        for (int k = 0; k < m && k < MOST; k++) add(p[k]);
    }
#else
    add(first);
    for (int before = -1; before != n;) {
        before = n;
        DIR *d = opendir("/proc");
        for (struct dirent *e; d && (e = readdir(d));) {
            struct one o;
            pid_t from[2], pid = atoi(e->d_name);
            if (pid > 1 && look(pid, &o, from) && (known(from[0]) || from[1] == first)) add(pid);
        }
        if (d) closedir(d);
    }
#endif
    for (int i = 0; i < n; i++) bytes += all[i].bytes;
    return bytes;
}

static void end_all(pid_t first) {
    for (int turn = 0; turn < 300; turn++) {
        count(first);
        if (!n) break;
        for (int i = 0; i < n; i++) kill(all[i].pid, SIGKILL);
        while (waitpid(-1, NULL, WNOHANG) > 0) {}
        usleep(10000);
    }
}

static int free_part(void) {
#ifdef __APPLE__
    int is = 100;
    size_t len = sizeof is;
    return sysctlbyname("kern.memorystatus_level", &is, &len, NULL, 0) ? 100 : is;
#else
    unsigned long long whole = 0, left = 0;
    FILE *f = fopen("/proc/meminfo", "r");
    if (!f) return 100;
    if (fscanf(f, "MemTotal: %llu kB MemFree: %*u kB MemAvailable: %llu", &whole, &left) != 2) whole = left = 1;
    fclose(f);
    return (int)(left * 100 / whole);
#endif
}

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

static long long promised(const char *dir) {
    long long sum = 0;
    DIR *d = opendir(dir);
    for (struct dirent *e; d && (e = readdir(d));) {
        char path[1200];
        long long mb = 0;
        pid_t pid = atoi(e->d_name);
        if (pid < 2) continue;
        snprintf(path, sizeof path, "%s/%d", dir, pid);
        if (kill(pid, 0) && errno == ESRCH) { unlink(path); continue; }
        FILE *f = fopen(path, "r");
        if (f && fscanf(f, "%lld", &mb) == 1) sum += mb;
        if (f) fclose(f);
    }
    if (d) closedir(d);
    return sum;
}

static void asked(int s) { stop = s; }

int main(int argc, char **argv) {
    long long most = argc > 3 ? atoll(argv[1]) : 0;
    double seconds = argc > 3 ? atof(argv[2]) : 0, began = now();
    const char *dir = getenv("HOLD_DIR"), *whole = getenv("HOLD_ALL"), *keep = getenv("HOLD_FREE");
    int must = keep ? atoi(keep) : 15;
    if (most < 1 || seconds <= 0) return fprintf(stderr, "use: hold MB SECONDS PROGRAM [ARGS]\n"), 125;
    if (free_part() < must) return fprintf(stderr, "hold: only %d %% of the memory is free, not started\n", free_part()), 125;
    if (dir) {
        snprintf(mine, sizeof mine, "%s/%d", dir, getpid());
        snprintf(end, sizeof end, "%s/end-%d", dir, getpid());
        FILE *f = fopen(mine, "w");
        if (!f) return perror(mine), 125;
        fprintf(f, "%lld\n", most), fclose(f);
        long long sum = promised(dir);
        if (whole && sum > atoll(whole)) return unlink(mine), fprintf(stderr, "hold: %lld MB would be promised, %s are allowed together, not started\n", sum, whole), 125;
    }
    signal(SIGTERM, asked), signal(SIGINT, asked), signal(SIGHUP, asked);
    pid_t first = fork();
    if (!first) {
        signal(SIGTERM, SIG_DFL), signal(SIGINT, SIG_DFL), signal(SIGHUP, SIG_DFL);
        setpgid(0, 0);
        execvp(argv[3], argv + 3);
        perror(argv[3]);
        _exit(127);
    }
    if (first < 0) return perror("fork"), 125;
    setpgid(first, first);
    int status = 0, code = -1;
    uint64_t top = 0;
    while (code < 0) {
        uint64_t bytes = count(first);
        if (bytes > top) top = bytes;
        if (bytes > (uint64_t)most << 20) fprintf(stderr, "hold: ended, %llu MB in use, %lld allowed\n", (unsigned long long)bytes >> 20, most), code = 137;
        else if (free_part() < must) fprintf(stderr, "hold: ended, only %d %% of the machine's memory is free\n", free_part()), code = 137;
        else if (now() - began > seconds) fprintf(stderr, "hold: ended after %.0f s\n", seconds), code = 124;
        else if (stop || (dir && !unlink(end))) fprintf(stderr, "hold: asked to end\n"), code = 128 + stop;
        else if (waitpid(first, &status, WNOHANG) == first) code = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
        else usleep(10000);
    }
    end_all(first);
    if (mine[0]) unlink(mine);
    if (getenv("HOLD_SAY")) fprintf(stderr, "hold: at most %llu MB, %.1f s\n", (unsigned long long)top >> 20, now() - began);
    return code;
}
