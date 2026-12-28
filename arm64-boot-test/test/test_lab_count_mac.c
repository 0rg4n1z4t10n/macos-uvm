/* test_lab_count_mac.c FOLDER: count_folder beside the disk's own free space, for copies on APFS that are then changed. */
#include "../src/lab-count-mac.h"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/clonefile.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define MB 1048576ll
static char folder[1024];
static int bad;
static long long free_before, count_before;
static const char *at(const char *name) { static char p[4][1100]; static int i; char *q = p[i++ % 4]; return snprintf(q, sizeof p[0], "%s/%s", folder, name), q; }
static long long free_now(void) { struct statfs s; sync(); usleep(1500000); sync(); return statfs(folder, &s) ? 0 : (long long)s.f_bfree * s.f_bsize; }

static void fill(const char *name, long long from, long long size) {
    int f = open(at(name), O_WRONLY | O_CREAT, 0600);
    char *b = malloc(MB);
    for (long long i = 0; i < size; i += MB) arc4random_buf(b, MB), pwrite(f, b, MB, from + i);
    fsync(f), close(f), free(b);
}

static void copy(const char *from, const char *to) { if (clonefile(at(from), at(to), 0)) perror("clonefile"), bad++; }

static void say(const char *what, int n, const char *const *names) {
    long long taken = free_before - free_now(), counted = count_folder(folder) - count_before, off = counted - taken;
    int fine = off > -12 * MB && off < 12 * MB;
    printf("%s: %s: counted %lld MB, the disk says %lld\n", fine ? "right" : off < 0 ? "TOO LOW" : "too high", what, counted / MB, taken / MB);
    if (off <= -12 * MB) bad++;
    uint64_t first = 0;
    for (int i = 0; i < n; i++) {
        uint64_t clone = 0;
        long long own = 0;
        uint32_t copies = 0;
        struct stat s;
        int r = count_ask(at(names[i]), &clone, &own, &copies);
        if (!i) first = clone;
        stat(at(names[i]), &s);
        int f = open(at(names[i]), O_RDONLY);
        struct log2phys p = {.l2p_contigbytes = 512 * MB, .l2p_devoffset = 0};
        int m = fcntl(f, F_LOG2PHYS_EXT, &p);
        printf("  %s: %d, %lld MB, its own %lld, %s, %u copies; map %d, %lld MB in one piece\n", names[i], r, (long long)s.st_blocks / 2048, own / MB, clone == first ? "the first one's id" : "another id", copies, m, (long long)p.l2p_contigbytes / MB);
        close(f);
    }
}

int main(int n, char **v) {
    if (n < 2) return 2;
    snprintf(folder, sizeof folder, "%s/count", v[1]);
    mkdir(folder, 0700);
    free_before = free_now(), count_before = count_folder(folder);
#define SAY(what, ...) say(what, sizeof (const char *[]){__VA_ARGS__} / sizeof(char *), (const char *const[]){__VA_ARGS__})
    fill("a", 0, 200 * MB), SAY("a file of 200 MB", "a");
    copy("a", "b"), SAY("and a copy", "a", "b");
    fill("b", 40 * MB, 60 * MB), SAY("60 MB of the copy changed", "a", "b");
    fill("b", 200 * MB, 50 * MB), SAY("and 50 MB added to it", "a", "b");
    copy("a", "c"), fill("c", 100 * MB, 50 * MB), SAY("a second copy, 50 MB elsewhere changed", "a", "b", "c");
    copy("b", "d"), SAY("a copy of the first copy", "a", "b", "c", "d");
    link(at("a"), at("e")), SAY("a second name", "a", "e");
    unlink(at("a")), unlink(at("e")), SAY("the original deleted", "b", "c", "d");
    fill("d", 0, 250 * MB), SAY("a copy changed all over", "b", "c", "d");
    for (int i = 0; i < 4000; i++) { char name[24]; snprintf(name, sizeof name, "small%d", i); close(open(at(name), O_WRONLY | O_CREAT, 0600)); }
    struct timespec x, y;
    clock_gettime(CLOCK_MONOTONIC, &x), count_folder(folder), clock_gettime(CLOCK_MONOTONIC, &y);
    printf("counting 4,000 files takes %.1f ms\ncopies: %d counted too low\n", (y.tv_sec - x.tv_sec) * 1e3 + (y.tv_nsec - x.tv_nsec) / 1e6, bad);
    return bad != 0;
}
