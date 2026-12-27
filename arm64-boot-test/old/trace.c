/* uvm-trace SECONDS: what Core Animation, SkyLight and the graphics drivers note while they work, from the kernel's own trace buffer, one line per note. Root only. */
#include <mach/mach_time.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <unistd.h>

enum { TRACE = 24, ENABLE = 3, SETBUF, SETUP = 6, REMOVE, SETREG, READ = 10 };
typedef struct { uint64_t time, arg[4], thread; uint32_t what, cpu; uint64_t none; } note;
typedef struct { unsigned type, value1, value2, value3, value4; } range;

static int ask(int what, int value, void *p, size_t *n) {
    int name[] = {CTL_KERN, TRACE, what, value};
    size_t none = 0;
    int bad = sysctl(name, 4, p, n ? n : &none, NULL, 0);
    if (bad) fprintf(stderr, "trace: step %d: %s\n", what, strerror(errno));
    return bad;
}

int main(int argc, char **argv) {
    const size_t most = 400000;
    range r = {0x10000, 0x1f, 0xf0, 0, 0};
    size_t rn = sizeof r;
    double seconds = argc > 1 ? atof(argv[1]) : 2;
    ask(REMOVE, 0, NULL, NULL);
    if (ask(SETBUF, (int)most, NULL, NULL) || ask(SETUP, 0, NULL, NULL) || ask(SETREG, 0, &r, &rn) || ask(ENABLE, 1, NULL, NULL)) return 1;
    usleep((useconds_t)(seconds * 1e6));
    ask(ENABLE, 0, NULL, NULL);
    note *b = calloc(most, sizeof *b);
    size_t n = most * sizeof *b;
    if (!b || ask(READ, 0, b, &n)) return 1;
    ask(REMOVE, 0, NULL, NULL);
    mach_timebase_info_data_t t;
    mach_timebase_info(&t);
    uint64_t first = n ? b[0].time & 0xffffffffffffff : 0;
    for (size_t i = 0; i < n && i < most; i++) {
        static const char kind[] = " <>-";
        printf("%9.3f %x%c %llx:", (double)((b[i].time & 0xffffffffffffff) - first) * t.numer / t.denom / 1e6, b[i].what & ~3u, kind[b[i].what & 3], (unsigned long long)b[i].thread);
        for (int k = 0; k < 4; k++) printf(" %llx", (unsigned long long)b[i].arg[k]);
        printf("\n");
    }
    return 0;
}
