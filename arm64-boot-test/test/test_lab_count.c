/* test_lab_count.c: count_together on made-up files. Runs anywhere. */
#include "../src/lab-count.h"
#include <stdio.h>
static int bad;
static void is(long long got, long long want, const char *what) { if (got != want) bad++; printf("%s: %s, %lld\n", got == want ? "right" : "WRONG", what, got); }
#define SUM(...) count_together((count_file[]){__VA_ARGS__}, sizeof (count_file[]){__VA_ARGS__} / sizeof(count_file))
int main(void) {
    is(count_together(NULL, 0), 0, "nothing");
    is(SUM({0, 1, 100, 100}, {0, 2, 50, 50}), 150, "two files");
    is(SUM({0, 1, 100, 100}, {0, 1, 100, 100}), 100, "two names of one file");
    is(SUM({7, 1, 100, 0}, {7, 2, 100, 0}), 100, "a copy");
    is(SUM({7, 1, 100, 0}, {7, 2, 100, 0}, {7, 3, 100, 0}, {7, 3, 100, 0}), 100, "two copies, one with two names");
    is(SUM({7, 1, 100, 40}, {7, 2, 100, 40}), 140, "a copy of which 40 were changed");
    is(SUM({7, 1, 100, 40}, {7, 2, 130, 70}), 170, "and that grew by 30");
    is(SUM({7, 1, 100, 0}, {7, 2, 100, 50}, {7, 3, 100, 50}), 200, "two copies, each with another half changed");
    is(SUM({7, 1, 100, 0}), 100, "a copy whose original is elsewhere");
    is(SUM({7, 1, 100, 0}, {8, 2, 100, 0}), 200, "copies that macOS gives other ids count in full");
    is(SUM({7, 1, 100, -1}, {7, 2, 100, 200}), 200, "answers that make no sense count in full");
    printf("the count of a folder: %d wrong\n", bad);
    return bad != 0;
}
