/* Says which functions of a loaded library of Apple's use a text, and who calls those. Prints names and places only.
 * xref LIBRARY DEPTH TEXT... */
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach-o/loader.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static const struct mach_header_64 *h;
static const uint32_t *code;
static size_t words;
static uint64_t *starts;
static size_t nstarts;
static int depth;

static const void *part(const char *seg, const char *name, size_t *n) {
    unsigned long len = 0;
    const void *p = getsectiondata(h, seg, name, &len);
    *n = len;
    return p;
}

static void find_starts(void) {
    const uint8_t *p = (const uint8_t *)(h + 1);
    uint64_t text = 0, link = 0, link_off = 0, slide = 0;
    const struct linkedit_data_command *f = NULL;
    for (uint32_t i = 0; i < h->ncmds; i++, p += ((const struct load_command *)p)->cmdsize) {
        const struct segment_command_64 *s = (const void *)p;
        if (s->cmd == LC_SEGMENT_64 && !strcmp(s->segname, "__TEXT")) text = s->vmaddr, slide = (uint64_t)h - text;
        if (s->cmd == LC_SEGMENT_64 && !strcmp(s->segname, "__LINKEDIT")) link = s->vmaddr, link_off = s->fileoff;
        if (s->cmd == LC_FUNCTION_STARTS) f = (const void *)p;
    }
    const uint8_t *d = (const uint8_t *)(link + slide + f->dataoff - link_off), *end = d + f->datasize;
    starts = malloc(f->datasize * sizeof *starts);
    for (uint64_t at = (uint64_t)h; d < end;) {
        uint64_t v = 0;
        for (int shift = 0;; shift += 7) { v |= (uint64_t)(*d & 0x7f) << shift; if (!(*d++ & 0x80)) break; }
        if (!v) break;
        starts[nstarts++] = at += v;
    }
}

static uint64_t function_of(uint64_t a) {
    size_t lo = 0, hi = nstarts;
    while (hi - lo > 1) { size_t m = (lo + hi) / 2; if (starts[m] <= a) lo = m; else hi = m; }
    return starts[lo];
}

static const char *name(uint64_t a) {
    static char line[300];
    char cmd[80];
    snprintf(cmd, sizeof cmd, "atos -p %d %#llx 2>/dev/null", getpid(), a);
    FILE *f = popen(cmd, "r");
    if (!f || !fgets(line, sizeof line, f)) strcpy(line, "?\n");
    if (f) pclose(f);
    line[strcspn(line, "\n")] = 0;
    return line;
}

/* The places that lead to TO: calls, jumps and addresses made of two instructions. */
static int users(uint64_t to, uint64_t *out, int room) {
    int n = 0;
    uint64_t page[32] = {0};
    for (size_t i = 0; i < words && n < room; i++) {
        uint32_t w = code[i];
        uint64_t at = (uint64_t)(code + i);
        if ((w & 0x7c000000) == 0x14000000) {
            if (at + (uint64_t)((int64_t)((uint64_t)w << 38) >> 36) == to) out[n++] = at;
        } else if ((w & 0x9f000000) == 0x90000000) {
            int64_t p = (int64_t)(((uint64_t)(w >> 5 & 0x7ffff) << 2 | (w >> 29 & 3)) << 43) >> 31;
            page[w & 31] = (at & ~0xfffull) + (uint64_t)p;
        } else if ((w & 0x9f000000) == 0x10000000) {
            int64_t p = (int64_t)(((uint64_t)(w >> 5 & 0x7ffff) << 2 | (w >> 29 & 3)) << 43) >> 43;
            if (at + (uint64_t)p == to) out[n++] = at;
        } else if ((w & 0xffc00000) == 0x91000000 && page[w >> 5 & 31] && page[w >> 5 & 31] + (w >> 10 & 0xfff) == to) out[n++] = at;
    }
    return n;
}

static void has_thirty(uint64_t f) {
    const uint32_t *p = (const uint32_t *)f;
    for (int i = 0; i < 1200 && (i == 0 || function_of((uint64_t)(p + i)) == f); i++) {
        if ((p[i] & 0xffffffe0) == 0xd2958000) printf(" [30 s in ns at +%#x]", i * 4);
        if ((p[i] & 0xffffffe0) == 0x1e67d000) printf(" [30.0 at +%#x]", i * 4);
    }
}

static void up(uint64_t f, int level) {
    static uint64_t seen[400];
    static int n;
    uint64_t at[40];
    for (int i = 0; i < n; i++) if (seen[i] == f) return;
    if (n < 400) seen[n++] = f;
    if (level > depth) return;
    int k = users(f, at, 40);
    for (int i = 0; i < k; i++) {
        uint64_t g = function_of(at[i]);
        if (g == f) continue;
        printf("%*s< %s", level * 2, "", name(at[i]));
        has_thirty(g);
        puts("");
        up(g, level + 1);
    }
}

/* A text, or a constant string object that holds one, at A. */
static const char *text_at(uint64_t a) {
    const char *segs[] = {"__TEXT", "__TEXT", "__DATA_CONST", "__DATA", "__AUTH_CONST"}, *names[] = {"__oslogstring", "__cstring", "__cfstring", "__cfstring", "__cfstring"};
    for (int i = 0; i < 5; i++) {
        size_t n;
        const char *p = part(segs[i], names[i], &n);
        if (p && a >= (uint64_t)p && a < (uint64_t)p + n) return i < 2 ? (const char *)a : (a - (uint64_t)p) % 32 ? NULL : (const char *)(((const uint64_t *)a)[2] & 0x7fffffffffff);
    }
    return NULL;
}

int main(int argc, char **argv) {
    if (argc < 4 || !dlopen(argv[1], RTLD_NOW)) return printf("no library: %s\n", dlerror()), 1;
    depth = atoi(argv[2]);
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *n = _dyld_get_image_name(i), *a = strrchr(n, '/'), *b = strrchr(argv[1], '/');
        if (!strcmp(a, b)) h = (const void *)_dyld_get_image_header(i);
    }
    size_t n;
    code = part("__TEXT", "__text", &n);
    words = n / 4;
    find_starts();
    FILE *all = fopen("/tmp/starts", "w");
    for (size_t i = 0; i < nstarts; i++) fprintf(all, "%#llx\n", starts[i]);
    fclose(all);
    setvbuf(stdout, NULL, _IOLBF, 0);
    for (int t = 3; t < argc; t++) {
        /* "=NAME": the functions whose name holds NAME, found among those that a text or another function led to, or by asking for all. */
        if (!strcmp(argv[t], "+30")) {
            for (size_t i = 0; i < nstarts; i++) {
                const uint32_t *q = (const uint32_t *)starts[i], *end = i + 1 < nstarts ? (const uint32_t *)starts[i + 1] : q;
                for (const uint32_t *w = q; w < end; w++)
                    if ((*w & 0xffffffe0) == 0xd2958000 && (w[1] & 0xffffffe0) == 0xf2bf8460) printf("30 s in ns: %s\n", name((uint64_t)w));
                    else if ((*w & 0xffffffe0) == 0x1e67d000) printf("30.0: %s\n", name((uint64_t)w));
            }
            continue;
        }
        /* "@N": who sets the first argument to N, and whom it then calls. */
        if (argv[t][0] == '@') {
            uint32_t v = (uint32_t)strtoul(argv[t] + 1, NULL, 0);
            for (size_t i = 0; i + 14 < words; i++) {
                if (code[i] != (0x52800000 | v << 5)) continue;
                for (int j = 1; j < 14; j++) {
                    uint32_t w = code[i + j];
                    if ((w & 0x7c000000) != 0x14000000) continue;
                    char from[300];
                    snprintf(from, sizeof from, "%s", name((uint64_t)(code + i)));
                    printf("%s: %s calls %s\n", argv[t], from, name((uint64_t)(code + i + j) + (uint64_t)((int64_t)((uint64_t)w << 38) >> 36)));
                    break;
                }
            }
            continue;
        }
        /* "&NAME": the messages that a server made by MIG takes, from the table that the function NAME uses. */
        if (argv[t][0] == '&') {
            char cmd[300], line[400];
            snprintf(cmd, sizeof cmd, "/tmp/names.sh %d '%s'", getpid(), argv[t] + 1);
            FILE *f = popen(cmd, "r");
            unsigned long long a;
            while (f && fgets(line, sizeof line, f)) if (sscanf(line, "%llx", &a) == 1) {
                printf("server %s", strchr(line, ' ') + 1);
                const uint32_t *w = (const uint32_t *)(uintptr_t)a;
                uint64_t page[32] = {0};
                for (int i = 0; i < 40; i++) {
                    if ((w[i] & 0x9f000000) == 0x90000000) page[w[i] & 31] = ((uint64_t)(w + i) & ~0xfffull) + (uint64_t)((int64_t)(((uint64_t)(w[i] >> 5 & 0x7ffff) << 2 | (w[i] >> 29 & 3)) << 43) >> 31);
                    if ((w[i] & 0xffc00000) != 0x91000000 || !page[w[i] >> 5 & 31]) continue;
                    const uint8_t *s = (const uint8_t *)(uintptr_t)(page[w[i] >> 5 & 31] + (w[i] >> 10 & 0xfff));
                    int from = ((const int *)s)[2], to = ((const int *)s)[3];
                    printf(" table: messages %d to %d, at most %u bytes\n", from, to, ((const uint32_t *)s)[4]);
                    for (int k = 0; k < to - from && k < 60; k++) {
                        const uint64_t *r = (const uint64_t *)(s + 32 + 40 * k);
                        uint64_t stub = r[1] & 0x7fffffffffull;
                        printf("  %d: %s, %u arguments, %u descriptors, answer at most %u bytes\n", from + k, stub ? name(stub) : "none", (unsigned)r[2], (unsigned)(r[2] >> 32), (unsigned)r[4]);
                    }
                    break;
                }
            }
            if (f) pclose(f);
            continue;
        }
        /* "!NAME": the constants and calls of the functions of that name. */
        /* "!NAME" with "+OFFSET" behind it: only around that place. */
        bool look = argv[t][0] == '!';
        char *plus = look ? strrchr(argv[t], '+') : NULL;
        long middle = plus ? strtol(plus + 1, NULL, 0) : 0;
        if (plus) *plus = 0;
        if (argv[t][0] == '=' || look) {
            static char line[400];
            char cmd[300];
            snprintf(cmd, sizeof cmd, "/tmp/names.sh %d '%s'", getpid(), argv[t] + 1);
            FILE *f = popen(cmd, "r");
            unsigned long long a;
            while (f && fgets(line, sizeof line, f)) if (sscanf(line, "%llx", &a) == 1) {
                printf("function %s", strchr(line, ' ') + 1);
                if (!look) { up(a, 1); continue; }
                uint64_t page[32] = {0};
                for (const uint32_t *w = (const uint32_t *)(uintptr_t)a; function_of((uint64_t)w) == a && w < (const uint32_t *)(uintptr_t)a + (plus ? middle / 4 + 110 : 200); w++) {
                    bool quiet = plus && w < (const uint32_t *)(uintptr_t)a + middle / 4 - 110;
                    const char *said = NULL;
                    if ((*w & 0x9f000000) == 0x90000000) page[*w & 31] = ((uint64_t)w & ~0xfffull) + (uint64_t)((int64_t)(((uint64_t)(*w >> 5 & 0x7ffff) << 2 | (*w >> 29 & 3)) << 43) >> 31);
                    if (quiet) continue;
                    if ((*w & 0xffffffe0) == 0x1e67d000) printf("  +%#x 30.0\n", (int)((uint64_t)w - a));
                    if ((*w & 0x9f000000) == 0x10000000) said = text_at((uint64_t)w + (uint64_t)((int64_t)(((uint64_t)(*w >> 5 & 0x7ffff) << 2 | (*w >> 29 & 3)) << 43) >> 43));
                    if ((*w & 0xffc00000) == 0x91000000 && page[*w >> 5 & 31]) said = text_at(page[*w >> 5 & 31] + (*w >> 10 & 0xfff));
                    if (said) printf("  +%#x \"%.90s\"\n", (int)((uint64_t)w - a), said);
                    if ((*w & 0x7fe0001f) < 0x52800008 && (*w & 0x7fe00000) == 0x52800000) printf("  +%#x x%u = %#x\n", (int)((uint64_t)w - a), *w & 31, *w >> 5 & 0xffff);
                    if ((*w & 0x7f80001f) == 0x7100001f) printf("  +%#x compares x%u with %#x\n", (int)((uint64_t)w - a), *w >> 5 & 31, *w >> 10 & 0xfff);
                    if ((*w & 0xff000010) == 0x54000000 || (*w & 0x7e000000) == 0x34000000) printf("  +%#x if to +%#x\n", (int)((uint64_t)w - a), (int)((uint64_t)w - a) + ((int32_t)(*w << 8) >> 13) * 4);
                    if ((*w & 0x7e000000) == 0x36000000) printf("  +%#x bit to +%#x\n", (int)((uint64_t)w - a), (int)((uint64_t)w - a) + ((int32_t)(*w << 13) >> 18) * 4);
                    if ((*w & 0xfffff000) == 0xd73f0000 || (*w & 0xfffffc1f) == 0xd63f0000) printf("  +%#x calls a pointer\n", (int)((uint64_t)w - a));
                    if ((*w & 0xfc000000) == 0x94000000) printf("  +%#x calls %s\n", (int)((uint64_t)w - a), name((uint64_t)w + (uint64_t)((int64_t)((uint64_t)*w << 38) >> 36)));
                }
            }
            if (f) pclose(f);
            continue;
        }
        const char *places[] = {"__oslogstring", "__cstring"};
        for (int s = 0; s < 2; s++) {
            const char *p = part("__TEXT", places[s], &n), *end = p + n;
            for (; p && p < end; p += strlen(p) + 1) {
                if (!strstr(p, argv[t])) continue;
                printf("text \"%s\"\n", argv[t]);
                uint64_t at[20];
                int k = users((uint64_t)p, at, 20);
                for (int i = 0; i < k; i++) {
                    uint64_t f = function_of(at[i]);
                    printf(" in %s", name(at[i]));
                    has_thirty(f);
                    puts("");
                    up(f, 1);
                }
            }
        }
    }
    return 0;
}
