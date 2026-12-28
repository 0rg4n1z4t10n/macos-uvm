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

static void say(const char *what) {
    long long taken = free_before - free_now(), counted = count_folder(folder) - count_before, off = counted - taken;
    int fine = off > -12 * MB && off < 12 * MB;
    printf("%s: %s: counted %lld MB, the disk says %lld\n", fine ? "right" : off < 0 ? "TOO LOW" : "too high", what, counted / MB, taken / MB);
    if (off <= -12 * MB) bad++;
}

int main(int n, char **v) {
    if (n < 2) return 2;
    snprintf(folder, sizeof folder, "%s/count", v[1]);
    mkdir(folder, 0700);
    free_before = free_now(), count_before = count_folder(folder);
    fill("a", 0, 200 * MB), say("a file of 200 MB");
    copy("a", "b"), say("and a copy");
    fill("b", 40 * MB, 60 * MB), say("60 MB of the copy changed");
    fill("b", 200 * MB, 50 * MB), say("and 50 MB added to it");
    copy("a", "c"), fill("c", 100 * MB, 50 * MB), say("a second copy, 50 MB elsewhere changed");
    copy("b", "d"), say("a copy of the first copy");
    link(at("a"), at("e")), say("a second name");
    unlink(at("a")), unlink(at("e")), say("the original deleted");
    fill("d", 0, 250 * MB), say("a copy changed all over");
    copy("b", "f");
    int f = open(at("f"), O_WRONLY);
    for (int i = 0; i < 8000; i++) pwrite(f, folder, 512, (long long)arc4random_uniform(50000) * 4096 + 256);
    ftruncate(f, 900 * MB), pwrite(f, folder, 512, 1000 * MB), close(f);
    say("a copy changed in 8,000 places, with a hole");
    /* A file of the user beside the folder: only what the session changes in its copy counts. */
    char theirs[1100];
    snprintf(theirs, sizeof theirs, "%s/theirs", v[1]);
    long long then = count_folder_in(folder, v[1]);
    fill("g", 0, 200 * MB), rename(at("g"), theirs);
    if (clonefile(theirs, at("h"), 0)) perror("clonefile"), bad++;
    long long copied = count_folder_in(folder, v[1]) - then;
    fill("h", 40 * MB, 60 * MB);
    long long changed = count_folder_in(folder, v[1]) - then;
    int fair = copied < 2 * MB && changed > 58 * MB && changed < 64 * MB;
    printf("%s: a copy of a file outside takes %lld MB, and %lld after 60 MB of it changed\n", fair ? "right" : "WRONG", copied / MB, changed / MB);
    if (!fair) bad++;
    unlink(theirs), unlink(at("h"));
    struct timespec x, y;
    clock_gettime(CLOCK_MONOTONIC, &x), count_folder(folder), clock_gettime(CLOCK_MONOTONIC, &y);
    printf("counting again takes %.1f ms\n", (y.tv_sec - x.tv_sec) * 1e3 + (y.tv_nsec - x.tv_nsec) / 1e6);
    f = open(at("f"), O_WRONLY), pwrite(f, folder, 1, 0), close(f);
    clock_gettime(CLOCK_MONOTONIC, &x), count_folder(folder), clock_gettime(CLOCK_MONOTONIC, &y);
    printf("and after a change in that copy %.1f ms\n", (y.tv_sec - x.tv_sec) * 1e3 + (y.tv_nsec - x.tv_nsec) / 1e6);
    for (int i = 0; i < 4000; i++) { char name[24]; snprintf(name, sizeof name, "small%d", i); close(open(at(name), O_WRONLY | O_CREAT, 0600)); }
    clock_gettime(CLOCK_MONOTONIC, &x), count_folder(folder), clock_gettime(CLOCK_MONOTONIC, &y);
    printf("counting 4,000 files takes %.1f ms\ncopies: %d counted too low\n", (y.tv_sec - x.tv_sec) * 1e3 + (y.tv_nsec - x.tv_nsec) / 1e6, bad);
    return bad != 0;
}
