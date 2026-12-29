#include "stamp.h"
#include <ctype.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <sys/sysctl.h>
#endif

double wall_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_REALTIME, &t);
    return (double)t.tv_sec * 1e3 + (double)t.tv_nsec / 1e6;
}

double born_ms(void) {
#ifdef __APPLE__
    struct kinfo_proc p;
    size_t n = sizeof p;
    if (!sysctl((int[]){CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()}, 4, &p, &n, NULL, 0) && n) return (double)p.kp_proc.p_starttime.tv_sec * 1e3 + p.kp_proc.p_starttime.tv_usec / 1e3;
#endif
    return wall_ms();
}

static double at;
void set_click(double when) { at = when; }

double click_ms(void) {
    const char *said = at ? NULL : getenv("UVM_CLICK");
    if (!at) at = said ? strtod(said, NULL) : 0;
    if (!at) at = born_ms();
    return at;
}

void stamp(char *to, double when) {
    time_t s = (time_t)(when / 1e3);
    struct tm t;
    localtime_r(&s, &t);
    double since = when - click_ms(), much = since < 0 ? -since : since;
    bool long_ago = much > 999999; /* seconds then, in the same room */
    snprintf(to, STAMP_LENGTH + 1, "%02d:%02d:%02d.%03d %c%6.0f %s | ", t.tm_hour, t.tm_min, t.tm_sec, (int)(when - (double)s * 1e3) % 1000, since < 0 ? '-' : '+', long_ago ? fmin(floor(much / 1e3), 999999) : much, long_ago ? "s " : "ms");
}

bool has_stamp(const char *l) {
    static const char like[] = "00:00:00.000 ?";
    for (int i = 0; like[i]; i++)
        if (like[i] == '0' ? !isdigit((unsigned char)l[i]) : like[i] == '?' ? l[i] != '+' && l[i] != '-' : l[i] != like[i]) return false;
    return strnlen(l, STAMP_LENGTH) == STAMP_LENGTH && l[STAMP_LENGTH - 2] == '|';
}

#ifdef __APPLE__
static int out(void *cookie, const char *data, int size) {
    static bool within[3];
    int fd = (int)(intptr_t)cookie;
    char line[8192], head[STAMP_LENGTH + 1];
    size_t n = 0;
    double now = wall_ms();
    for (int i = 0; i < size; i++) {
        if (n > sizeof line - 2 * STAMP_LENGTH) (void)!write(fd, line, n), n = 0;
        if (!within[fd]) {
            char next[STAMP_LENGTH + 1] = "";
            memcpy(next, data + i, (size_t)(size - i < STAMP_LENGTH ? size - i : STAMP_LENGTH));
            if (data[i] != '\n' && !has_stamp(next)) stamp(head, now), memcpy(line + n, head, STAMP_LENGTH), n += STAMP_LENGTH;
        }
        line[n++] = data[i];
        within[fd] = data[i] != '\n';
    }
    if (n) (void)!write(fd, line, n);
    return size;
}

void stamp_output(void) {
    static char room[2][1 << 16];
    for (int fd = 1; fd < 3; fd++) {
        FILE *was = fd == 1 ? stdout : stderr, *f = funopen((void *)(intptr_t)fd, NULL, out, NULL, NULL);
        if (!f) continue;
        fflush(was);
        setvbuf(f, room[fd - 1], _IOLBF, sizeof room[0]);
        if (fd == 1) stdout = f;
        else stderr = f;
    }
}
#endif

void mark_at(int fd, double when, const char *text) {
    char line[1024];
    stamp(line, when);
    snprintf(line + STAMP_LENGTH, sizeof line - STAMP_LENGTH, "%s\n", text);
    (void)!write(fd, line, strlen(line));
}
